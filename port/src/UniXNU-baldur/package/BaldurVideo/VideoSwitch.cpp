// SPDX-License-Identifier: BSD-2-Clause-Patent
// debug.baldur_video_*, the running system's switches for the words baldur-video-*; each counts from the decoder's next power-up on.
// A file of its own: the kernel's sysctl headers have a struct session, the decoder's sources a namespace of that name.
#include "VideoSwitch.h"
#include "../BaldurPlatform/BaldurSwitch.h"

namespace {
struct Switch { const char *name, *text; uint32_t highest; };
constexpr Switch kSwitches[BALDUR_VIDEO_SWITCHES] = {
    {"baldur_video_watch", "a second core looks on when the video decoder stops answering: 0 no, 1 yes", 1},
};
struct sysctl_oid gOids[BALDUR_VIDEO_SWITCHES];

template <uint32_t kWhich>
int handle(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    uint32_t wanted;
    int changed;
    const int error = baldur_switch::number(oid, request, baldur_video_switch(kWhich), 0, kSwitches[kWhich].highest, &wanted, &changed);
    if (!error && changed) baldur_video_switch_set(kWhich, wanted);
    return error;
}
template <uint32_t kWhich>
void publish()
{
    baldur_switch::publish(gOids[kWhich], kSwitches[kWhich].name, handle<kWhich>, kSwitches[kWhich].text, baldur_switch::Who::Screen);
}
}  // namespace

extern "C" void baldur_video_switches(void)
{
    publish<BALDUR_VIDEO_WATCH>();
}
