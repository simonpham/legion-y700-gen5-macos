// samepic CLIP [software]: decodes every picture of CLIP with the hardware decoder and prints one line for each, in the order they are shown: the SHA-256 of
// its visible part, luma then chroma. A decoder has no freedom in what it makes of a film, so another one gives the same lines (samepic.sh: ffmpeg on the Mac).
// Exit status 1: a picture failed. Build and compare: tools/samepic/samepic.sh
#import <AVFoundation/AVFoundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <VideoToolbox/VideoToolbox.h>
static NSMutableDictionary<NSNumber *, NSString *> *lines;
static int bad;
static OSType kind;
static void picture(void *a, void *b, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef image, CMTime t, CMTime d)
{
    (void)a; (void)b; (void)flags; (void)d;
    if (status || !image) { @synchronized (lines) { if (!bad++) fprintf(stderr, "a picture failed: status %d, flags %#x\n", (int)status, (int)flags); } return; }
    const OSType format = CVPixelBufferGetPixelFormatType(image);
    const bool deep = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange;
    if ((!deep && format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && format != kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) ||
        CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly)) {
        @synchronized (lines) { if (!bad++) fprintf(stderr, "a picture cannot be read: format %08x\n", (unsigned)format); }
        return;
    }
    const CGRect seen = CVImageBufferGetCleanRect(image);
    const size_t w = (size_t)seen.size.width, h = (size_t)seen.size.height, each = deep ? 2 : 1;
    CC_SHA256_CTX sum;
    CC_SHA256_Init(&sum);
    for (size_t plane = 0; plane < 2; ++plane) {                    // the chroma plane has half the rows, and pairs of half the columns
        const uint8_t *at = CVPixelBufferGetBaseAddressOfPlane(image, plane);
        const size_t stride = CVPixelBufferGetBytesPerRowOfPlane(image, plane);
        for (size_t y = 0; y < (plane ? (h + 1) / 2 : h); ++y) CC_SHA256_Update(&sum, at + y * stride, (CC_LONG)((plane ? (w + 1) / 2 * 2 : w) * each));
    }
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    uint8_t out[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(out, &sum);
    NSMutableString *hex = [NSMutableString string];
    for (size_t i = 0; i < sizeof out; ++i) [hex appendFormat:@"%02x", out[i]];
    @synchronized (lines) { lines[@(CMTimeGetSeconds(t))] = hex; kind = format; }
}
int main(int argc, char **argv)
{
    if (argc < 2) { fprintf(stderr, "samepic CLIP [software]\n"); return 2; }
    @autoreleasepool {
        lines = [NSMutableDictionary dictionary];
        const bool software = argc > 2 && !strcmp(argv[2], "software");
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1);
        AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:@(argv[1])]];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
#pragma clang diagnostic pop
        AVAssetReader *reader = track ? [AVAssetReader assetReaderWithAsset:asset error:nil] : nil;
        if (!reader) { fprintf(stderr, "cannot read the clip\n"); return 2; }
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
        [reader addOutput:output]; [reader startReading];
        VTDecompressionSessionRef session = NULL;
        const VTDecompressionOutputCallbackRecord back = {picture, NULL};
        OSStatus status = 0;
        for (CMSampleBufferRef s; !status && (s = [output copyNextSampleBuffer]); CFRelease(s)) {
            if (!CMSampleBufferGetNumSamples(s)) continue;
            NSDictionary *who = software ? @{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @NO}
                                         : @{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: @YES};
            if (!session) status = VTDecompressionSessionCreate(NULL, CMSampleBufferGetFormatDescription(s), (__bridge CFDictionaryRef)who,
                                                                (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &back, &session);
            VTDecodeInfoFlags info;
            if (!status) status = VTDecompressionSessionDecodeFrame(session, s, kVTDecodeFrame_EnableAsynchronousDecompression, NULL, &info);
        }
        if (session) { VTDecompressionSessionWaitForAsynchronousFrames(session); VTDecompressionSessionInvalidate(session); CFRelease(session); }
        for (NSNumber *t in [lines.allKeys sortedArrayUsingSelector:@selector(compare:)]) puts(lines[t].UTF8String);
        fprintf(stderr, "%s: %lu pictures, %d bad, status %d, format %c%c%c%c\n", software ? "software" : "hardware", (unsigned long)lines.count, bad, (int)status,
                (char)(kind >> 24), (char)(kind >> 16), (char)(kind >> 8), (char)kind);
        return bad || status || !lines.count;
    }
}
