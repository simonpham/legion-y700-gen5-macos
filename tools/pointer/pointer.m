// pointer SECONDS [HZ=120]: moves the mouse pointer in a circle over whatever is on the main screen, as a hand with a mouse would. For measuring what the
// pointer alone costs: pointer.sh. Needs no permission (CGWarpMouseCursorPosition).
// clang -fobjc-arc -arch arm64 -mmacosx-version-min=14 -framework ApplicationServices pointer.m -o pointer
#import <ApplicationServices/ApplicationServices.h>
#include <math.h>
#include <mach/mach_time.h>
int main(int c, char **v) {
    const double seconds = c > 1 ? atof(v[1]) : 5, hz = c > 2 ? atof(v[2]) : 120;
    const CGRect b = CGDisplayBounds(CGMainDisplayID());
    mach_timebase_info_data_t t; mach_timebase_info(&t);
    const uint64_t step = (uint64_t)(1e9 / hz * t.denom / t.numer), start = mach_absolute_time();
    long n = 0;
    for (; n < (long)(seconds * hz); ++n) {
        const double a = 2 * M_PI * n / (hz * 2);                   // once round in two seconds
        CGWarpMouseCursorPosition(CGPointMake(CGRectGetMidX(b) + b.size.width * 0.3 * cos(a), CGRectGetMidY(b) + b.size.height * 0.3 * sin(a)));
        mach_wait_until(start + (uint64_t)(n + 1) * step);
    }
    printf("%ld moves\n", n);
}
