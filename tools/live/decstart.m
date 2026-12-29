// decstart CLIP STARTS PLAY REST [SOUND]: starts the hardware video decoder STARTS times on CLIP, PLAY seconds each at the clip's own speed, closes it and
// rests REST seconds (above 1.5 the driver switches the decoder off). With SOUND, afplay begins at the same moment, as with a film. One line a start.
// SPEED=4 hands the pictures over at four times the clip's speed, as a player does that fills its buffer.
// For backlog item 47: the same load every time, without a browser. Exit status 1: a start without pictures from the hardware.
// Build: xcrun clang -target arm64-apple-macos26.0 -O2 -Wall -Wextra -Werror -fobjc-arc tools/live/decstart.m -framework AVFoundation -framework CoreMedia
//   -framework CoreVideo -framework VideoToolbox -framework Foundation -o decstart && codesign -s - decstart     (then to ~/.y700/dec on the tablet)
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
static atomic_int good, bad, first_bad, first_status, first_flags;    // of the bad ones: the first one's place, status and flags
static void picture(void *a, void *b, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime t, CMTime d)
{
    (void)a; (void)b; (void)t; (void)d;
    if (!status && image) { atomic_fetch_add(&good, 1); return; }
    if (!atomic_fetch_add(&bad, 1)) { atomic_store(&first_bad, atomic_load(&good) + 1); atomic_store(&first_status, status); atomic_store(&first_flags, (int)flags); }
}
static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
int main(int argc, char **argv)
{
    if (argc < 5) { fprintf(stderr, "decstart CLIP STARTS PLAY REST [SOUND]\n"); return 2; }
    @autoreleasepool {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1);
        AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:@(argv[1])]];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
#pragma clang diagnostic pop
        AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:asset error:nil] : nil;
        if (!reader) { printf("cannot read the clip\n"); return 2; }
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
        [reader addOutput:output]; [reader startReading];
        NSMutableArray *samples = [NSMutableArray array];
        for (CMSampleBufferRef s; (s = [output copyNextSampleBuffer]);) { if (CMSampleBufferGetNumSamples(s)) [samples addObject:(__bridge id)s]; CFRelease(s); }
        if (!samples.count) { printf("no pictures in the clip\n"); return 2; }
        const int starts = atoi(argv[2]); const double play = atof(argv[3]), rest = atof(argv[4]), speed = getenv("SPEED") ? atof(getenv("SPEED")) : 1.0,
            step = 1.0 / track.nominalFrameRate / speed;
        int wrong = 0;
        for (int i = 1; i <= starts; ++i) {
            atomic_store(&good, 0); atomic_store(&bad, 0);
            pid_t sound = 0;
            if (argc > 5) posix_spawn(&sound, "/usr/bin/afplay", NULL, NULL, (char *[]){"afplay", argv[5], NULL}, environ);
            const double t0 = now();
            VTDecompressionSessionRef session = NULL;
            const VTDecompressionOutputCallbackRecord back = {picture, NULL};
            OSStatus status = VTDecompressionSessionCreate(NULL, CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)samples[0]),
                (__bridge CFDictionaryRef)@{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES},
                (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &back, &session);
            for (NSUInteger n = 0; !status && n < samples.count && n * step < play; ++n) {
                const double wait = t0 + n * step - now();
                if (wait > 0) usleep((useconds_t)(wait * 1e6));
                VTDecodeInfoFlags info;
                status = VTDecompressionSessionDecodeFrame(session, (__bridge CMSampleBufferRef)samples[n], kVTDecodeFrame_EnableAsynchronousDecompression, NULL, &info);
            }
            if (session) { VTDecompressionSessionWaitForAsynchronousFrames(session); VTDecompressionSessionInvalidate(session); CFRelease(session); }
            const int ok = atomic_load(&good), no = atomic_load(&bad);
            char at[16]; const time_t t = time(NULL); strftime(at, sizeof at, "%H:%M:%S", localtime(&t));
            printf("%d %s: %d pictures, %d bad, status %d, %.0f ms", i, at, ok, no, (int)status, (now() - t0) * 1e3);
            if (no) printf("; the first bad one after %d good, status %d, flags %#x", atomic_load(&first_bad) - 1, atomic_load(&first_status), atomic_load(&first_flags));
            printf("\n"); fflush(stdout);
            wrong += !ok || no || status;
            if (sound) { kill(sound, SIGTERM); waitpid(sound, NULL, 0); }
            usleep((useconds_t)(rest * 1e6));
        }
        printf("%d starts, %d wrong\n", starts, wrong);
        return wrong ? 1 : 0;
    }
}
