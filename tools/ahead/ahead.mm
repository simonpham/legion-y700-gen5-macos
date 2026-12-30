// tools/ahead: how long the desktop waits for the graphics chip while a game is busy. One process hands in jobs of some milliseconds and keeps N of them ahead, as a game
// does that does not wait; this one hands in a tiny job every 8 ms, as WindowServer does, and measures until it is done.
// ahead [JOB_MS [SECONDS [N...]]]      one line for each N (default: 4 ms, 3 s, 0 1 3 8 32 64)
// Build: clang++ -arch arm64e -mmacosx-version-min=26.0 -fobjc-arc -framework Foundation -framework Metal ahead.mm -o ahead
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <sys/wait.h>
#include <vector>
extern char **environ;

static double now() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }                // ms

struct Chip {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue;
    id<MTLComputePipelineState> state;
    id<MTLBuffer> out;
    explicit Chip(unsigned most)
    {
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
            "kernel void work(device float4 *out [[buffer(0)]], constant uint &rounds [[buffer(1)]], uint at [[thread_position_in_grid]]) {\n"
            "  float4 a = float4(at) * 1e-4f + float4(0.1f, 0.2f, 0.3f, 0.4f), b = a.yzwx;\n"
            "  for (uint n = 0; n < rounds; ++n) { a = fma(a, b, float4(0.37f)); b = fma(b.wxyz, float4(-0.61f), a); a = fract(a); }\n"
            "  out[at] = a + b; }" options:nil error:&error];
        state = [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"work"] error:&error];
        if (!state) { printf("no program: %s\n", error.description.UTF8String); exit(2); }
        queue = [device newCommandQueueWithMaxCommandBufferCount:most];
        out = [device newBufferWithLength:16 * 65536 options:MTLResourceStorageModePrivate];
    }
    id<MTLCommandBuffer> job(uint32_t rounds, unsigned lanes)
    {
        id<MTLCommandBuffer> commands = [queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
        [encoder setComputePipelineState:state];
        [encoder setBuffer:out offset:0 atIndex:0];
        [encoder setBytes:&rounds length:4 atIndex:1];
        [encoder dispatchThreads:MTLSizeMake(lanes, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [encoder endEncoding];
        return commands;
    }
    // Rounds for a job of so many milliseconds, measured on the chip at its working clock.
    uint32_t roundsFor(double ms)
    {
        uint32_t rounds = 2000;
        for (int n = 0; n < 12; ++n) {
            id<MTLCommandBuffer> c = job(rounds, 65536);
            [c commit]; [c waitUntilCompleted];
            const double took = (c.GPUEndTime - c.GPUStartTime) * 1e3;
            if (took > 0) rounds = uint32_t(std::clamp(rounds * ms / took, 16.0, 4e6));
        }
        return rounds;
    }
};

static int play(double ms, double seconds, unsigned ahead)
{
    Chip chip(512);
    const uint32_t rounds = chip.roundsFor(ms);
    dispatch_semaphore_t places = dispatch_semaphore_create(ahead);
    printf("playing\n"); fflush(stdout);
    const double end = now() + seconds * 1e3;
    unsigned jobs = 0;
    std::vector<double> stood;                                                               // how long the program stood in each commit
    while (now() < end) @autoreleasepool {
        dispatch_semaphore_wait(places, DISPATCH_TIME_FOREVER);
        id<MTLCommandBuffer> c = chip.job(rounds, 65536);
        [c addCompletedHandler:^(id<MTLCommandBuffer>) { dispatch_semaphore_signal(places); }];
        const double from = now();
        [c commit]; ++jobs;
        stood.push_back(now() - from);
    }
    for (unsigned n = 0; n < ahead; ++n) dispatch_semaphore_wait(places, DISPATCH_TIME_FOREVER);
    for (unsigned n = 0; n < ahead; ++n) dispatch_semaphore_signal(places);
    std::sort(stood.begin(), stood.end());
    printf("%u jobs %f %f\n", jobs, stood[stood.size() / 2], stood[stood.size() * 99 / 100]);
    return 0;
}

int main(int count, char **words)
{
    @autoreleasepool {
        if (count == 5 && !strcmp(words[1], "play")) return play(atof(words[2]), atof(words[3]), unsigned(atoi(words[4])));
        const double ms = count > 1 ? atof(words[1]) : 4, seconds = count > 2 ? atof(words[2]) : 3;
        std::vector<unsigned> depths;
        for (int n = 3; n < count; ++n) depths.push_back(unsigned(atoi(words[n])));
        if (depths.empty()) depths = {0, 1, 3, 8, 32, 64};
        char self[1024]; uint32_t room = sizeof self; _NSGetExecutablePath(self, &room);
        Chip desktop(64);
        printf("%s, jobs of %g ms; the desktop's small job, from handing in to done:\n", desktop.device.name.UTF8String, ms);
        for (unsigned ahead : depths) {
            pid_t child = 0; int out[2]; FILE *said = nullptr;
            if (ahead) {
                if (pipe(out)) return 2;
                char a[32], b[32], c[32]; snprintf(a, sizeof a, "%g", ms); snprintf(b, sizeof b, "%g", seconds + 0.5); snprintf(c, sizeof c, "%u", ahead);
                char *arguments[] = {self, (char *)"play", a, b, c, nullptr};
                posix_spawn_file_actions_t actions; posix_spawn_file_actions_init(&actions);
                posix_spawn_file_actions_adddup2(&actions, out[1], 1); posix_spawn_file_actions_addclose(&actions, out[0]);
                if (posix_spawn(&child, self, &actions, nullptr, arguments, environ)) return 2;
                close(out[1]); said = fdopen(out[0], "r"); char line[128];
                while (fgets(line, sizeof line, said) && strncmp(line, "playing", 7)) {}
                usleep(300000);
            }
            std::vector<double> took;
            const double end = now() + seconds * 1e3;
            while (now() < end) @autoreleasepool {
                const double from = now();
                id<MTLCommandBuffer> c = desktop.job(16, 1024);
                [c commit]; [c waitUntilCompleted];
                const double t = now() - from;
                took.push_back(t);
                if (t < 8) usleep(useconds_t((8 - t) * 1000));
            }
            unsigned jobs = 0; double half = 0, most = 0;
            if (child) { char line[128]; while (fgets(line, sizeof line, said)) sscanf(line, "%u jobs %lf %lf", &jobs, &half, &most); fclose(said); int status; waitpid(child, &status, 0); }
            std::sort(took.begin(), took.end());
            printf("%3u ahead: half of them within %6.1f ms, 99 of 100 within %6.1f, the longest %6.1f; the game did %3.0f jobs a second and stood %.2f ms in commit (99 of 100: %.2f)\n", ahead, took[took.size() / 2],
                   took[took.size() * 99 / 100], took.back(), jobs / (seconds + 0.5), half, most);
            fflush(stdout);
        }
    }
    return 0;
}
