// SPDX-License-Identifier: BSD-2-Clause-Patent
// The GPU's own times for Metal, see JobTimes.h. Kept only while the ring has the GPU stamp its jobs (gpu-timeline=1).
#include <IOKit/IOLib.h>
#include <IOKit/IOReturn.h>
#include "JobTimes.h"

namespace {
baldur_job_times::Table gTimes;
}

// Each finished job, from NativeAdrenoSubmit::noteJobTime (scripts/baldur_adreno_submit.py), with the driver's lock held. STATUS: NativeAdrenoRing::timeline's,
// 31 if both stamps have been read.
extern "C" void baldur_job_times_note(uint32_t fence, int32_t pid, uint32_t status, uint64_t begin, uint64_t end, uint64_t given_us, uint64_t seen_us, uint64_t took_us)
{
    if (status & 2) gTimes.note(fence, pid, status == 31, begin, end, given_us, seen_us, took_us);
}

// The Metal driver's question, through the same tunnel as its others (scripts/build-baldur-adreno840.py): needs no lock.
extern "C" int32_t baldur_job_times_ask(int32_t pid, const void *input, size_t input_size, void *output, size_t output_size)
{
    struct {uint64_t first, last;} from;
    struct {uint64_t begin_ns, end_ns;} to = {};
    if (!input || input_size != sizeof from || !output || output_size != sizeof to) return kIOReturnBadArgument;
    memcpy(&from, input, sizeof from);
    if (from.first > UINT32_MAX || from.last > UINT32_MAX) return kIOReturnBadArgument;
    if (!gTimes.read(uint32_t(from.first), uint32_t(from.last), pid, &to.begin_ns, &to.end_ns)) return kIOReturnNotFound;
    memcpy(output, &to, sizeof to);
    return kIOReturnSuccess;
}
