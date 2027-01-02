// loopdecode FILE [LOOPS] [HOLD]: one decoder session plays the same clip again and again, as a Live Photo that loops does. After every round the decoder has to empty itself
// (VTDecompressionSessionFinishDelayedFrames) and then go on with the first picture. HOLD pictures are kept by us meanwhile, as a player keeps the ones it shows.
// Right: every frame comes back once, each round gives the same pictures as the first, and no round takes much longer than the others.
// Build: clang -fobjc-arc -O1 -o loopdecode loopdecode.m -framework Foundation -framework AVFoundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>

static NSMutableArray *held;
static int keep;
static uint64_t sum;
static int came, bad;

static uint64_t look(CVPixelBufferRef picture)                      // a few hundred bytes from all over the brightness plane
{
    uint64_t h = 1469598103934665603ull;
    CVPixelBufferLockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
    const bool planar = CVPixelBufferIsPlanar(picture);
    const uint8_t *base = planar ? CVPixelBufferGetBaseAddressOfPlane(picture, 0) : CVPixelBufferGetBaseAddress(picture);
    const size_t stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(picture, 0) : CVPixelBufferGetBytesPerRow(picture), rows = CVPixelBufferGetHeight(picture), wide = CVPixelBufferGetWidth(picture);
    for (size_t y = 3; base && y < rows; y += rows / 16 + 1)
        for (size_t x = 5; x < wide; x += wide / 24 + 1) h = (h ^ base[y * stride + x]) * 1099511628211ull;
    CVPixelBufferUnlockBaseAddress(picture, kCVPixelBufferLock_ReadOnly);
    return h;
}

static void picture(void *context, void *frame, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime at, CMTime length)
{
    @synchronized (held) {
        if (status || !image) { ++bad; return; }
        ++came;
        sum += look(image) * (uint64_t)(at.value + 7);              // whatever the order, the same pictures at the same times give the same sum
        [held addObject:(__bridge id)image];
        while ((int)held.count > keep) [held removeObjectAtIndex:0];
    }
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc < 2) return fprintf(stderr, "loopdecode FILE [LOOPS] [HOLD]\n"), 2;
        const int loops = argc > 2 ? atoi(argv[2]) : 60;
        keep = argc > 3 ? atoi(argv[3]) : 2;
        held = [NSMutableArray new];
        AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:@(argv[1])]];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
#pragma clang diagnostic pop
        AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
        AVAssetReaderTrackOutput *out = track ? [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil] : nil;
        if (!reader || !out) return fprintf(stderr, "no film in %s\n", argv[1]), 2;
        [reader addOutput:out];
        [reader startReading];
        NSMutableArray *frames = [NSMutableArray new];
        for (CMSampleBufferRef s; frames.count < 300 && (s = [out copyNextSampleBuffer]); CFRelease(s)) if (CMSampleBufferGetNumSamples(s)) [frames addObject:(__bridge id)s];
        if (!frames.count) return fprintf(stderr, "no frames\n"), 2;
        CMVideoFormatDescriptionRef kind = CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)frames[0]);
        const CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(kind);
        VTDecompressionSessionRef session = NULL;
        const VTDecompressionOutputCallbackRecord back = {picture, NULL};
        const OSStatus made = VTDecompressionSessionCreate(NULL, kind, (__bridge CFDictionaryRef)@{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @YES},
                                                           (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &back, &session);
        if (made) return fprintf(stderr, "no decoder: %d\n", (int)made), 1;
        CFTypeRef hardware = NULL;
        VTSessionCopyProperty(session, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &hardware);
        uint64_t first = 0;
        int wrong = 0, short_ = 0, refused = 0;
        double slowest = 0, all = 0, quickest = 1e9;
        for (int round = 0; round < loops; ++round) {
            @autoreleasepool {
                came = 0; sum = 0;
                const CFAbsoluteTime from = CFAbsoluteTimeGetCurrent();
                for (id f in frames)
                    if (VTDecompressionSessionDecodeFrame(session, (__bridge CMSampleBufferRef)f, kVTDecodeFrame_EnableAsynchronousDecompression | kVTDecodeFrame_EnableTemporalProcessing, NULL, NULL)) ++refused;
                VTDecompressionSessionFinishDelayedFrames(session);
                VTDecompressionSessionWaitForAsynchronousFrames(session);
                const double took = CFAbsoluteTimeGetCurrent() - from;
                all += took; slowest = MAX(slowest, took); quickest = MIN(quickest, took);
                @synchronized (held) {
                    if (!round) first = sum;
                    if (came != (int)frames.count) { ++short_; if (short_ < 4) printf("round %d: %d of %lu pictures\n", round + 1, came, (unsigned long)frames.count); }
                    else if (sum != first) { ++wrong; if (wrong < 4) printf("round %d: other pictures than the first\n", round + 1); }
                }
            }
        }
        const BOOL right = !bad && !refused && !short_ && !wrong;
        printf("%s: %d x %d, %s, %d rounds of %lu frames, %d kept: %d short, %d different, %d failed, %d refused; a round %.0f ms (%.0f to %.0f): %s\n", [@(argv[1]) lastPathComponent].UTF8String,
               size.width, size.height, hardware == kCFBooleanTrue ? "chip" : "processor", loops, (unsigned long)frames.count, keep, short_, wrong, bad, refused, all / loops * 1e3, quickest * 1e3, slowest * 1e3,
               right ? "right" : "WRONG");
        VTDecompressionSessionInvalidate(session);
        return !right;
    }
}
