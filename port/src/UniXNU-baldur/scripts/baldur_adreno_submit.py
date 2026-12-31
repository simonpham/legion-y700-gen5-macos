#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""baldur_adreno_submit.py IN OUT: upstream's NativeAdrenoSubmit.cpp as this board builds it. The kernel's build (build-baldur-adreno840.py) and the
tests on the Mac (package/adreno840/tests/gpu_hang_driver.sh) both take it from here, so what is tested is what runs."""
import sys
from pathlib import Path

EDITS = (
    # The hang rule, the fences a restart threw away, and the board's wake-up call (BaldurGpuHang.inc).
    ('extern "C" boolean_t PE_parse_boot_argn(const char *,void *,int);\n',
     'extern "C" boolean_t PE_parse_boot_argn(const char *,void *,int);\n'
     '#include "BaldurGpuHang.inc"\n'
     'extern "C" {void baldur_gpu_use_note(int32_t pid,uint64_t us);void baldur_job_given(uint32_t fence,int32_t pid,uint32_t bytes,uint64_t now);\n'
     'void baldur_job_took(uint32_t fence,int32_t pid,uint32_t bytes,uint64_t us,uint64_t all_us,uint64_t now,bool desktop);\n'
     'void baldur_job_times_note(uint32_t fence,int32_t pid,uint32_t status,uint64_t begin,uint64_t end,uint64_t given_us,uint64_t seen_us,uint64_t took_us);}\n'),
    # A hang that the GPU recovery cannot replay is thrown away, and the restart writes its fence word so that everything behind it still runs: the
    # process that submitted it would otherwise be told its work was done. wait() answers kIOReturnAborted for such a fence, which NativeMetal
    # turns into an error on that one command buffer (patches/nm213/0002-lost-fence.patch).
    ('    if(!attached_ || poisoned_)return kIOReturnNotReady;\n'
     '    if(hasRetiringFenceAtOrBefore(fence))return kIOReturnBusy;\n',
     '    if(!attached_ || poisoned_)return kIOReturnNotReady;\n'
     '    if(baldurFenceLost(fence))return kIOReturnAborted;\n'
     '    if(hasRetiringFenceAtOrBefore(fence))return kIOReturnBusy;\n'),
    # Three hangs within a minute and the process may submit no more (NativeAdrenoVm::noteHang): the sixth would be one restart too many
    # (BaldurGpuRecover.h), and the desktop would lose the GPU with it. Never WindowServer.
    # By rule 2 the other waiting jobs of the queue that hung go too: their words are dropped, so the replay gives the ring an empty job with
    # their fence. Queue 0 is a program that does not name its queues.
    ('        vm->noteHang(vm!=vm_);out->guilty=vm;\n',
     '        const uint64_t now=clock && clock->now_us?clock->now_us(clock->cookie):0;\n'
     '        const bool locked=vm->unusable();\n'
     '        vm->noteHang(vm!=vm_ && !guilty->is_ws,now);out->guilty=vm;\n'
     '        if(vm->unusable() && !locked)IOLog("BALDUR GpuRecover: process %d has stopped the GPU again and again: it gets no more of it\\n",guilty->owner);\n'
     '        baldurNoteLostFence(hung,now);\n'
     '        if(baldurHangPatient() && vm!=vm_ && !guilty->is_ws && guilty->queue) {\n'
     '            unsigned dropped=0;\n'
     '            for(auto &job:jobs_)if(job.active && job.vm==guilty->vm && job.queue==guilty->queue && (int32_t)(job.fence-hung)>0) {\n'
     '                baldurNoteLostFence(job.fence,now);job.word_count=0;++dropped;\n'
     '            }\n'
     '            IOLog("BALDUR GpuHang: fence %u thrown away, and %u more of its queue\\n",hung,dropped);\n'
     '        }\n'),
    # The board is told that the GPU is needed before a single word of the ring is written, and again when the job is in it: that is what takes the
    # GX vote back (IFPC), what brings the GPU out of a slumber, with the caller's lock keeping every other ring user out, and what gives a GPU that
    # rests on a dark panel its memory back (DarkRest.h).
    ('    if(!attached_ || poisoned_)return kIOReturnNotReady;\n'
     '    /* msm_ioctl_gem_submit refuses a VM a hang made unusable. */\n',
     '    if(!attached_ || poisoned_)return kIOReturnNotReady;\n'
     '    const BaldurBoardJob board;\n'
     '    /* msm_ioctl_gem_submit refuses a VM a hang made unusable. */\n'),
    # Whose time the GPU spent (GpuUse.h), when (JobTimes.h), and what the line in front of it holds (JobOrder.h).
    ('    const uint32_t n=native_adreno_job_time[0];\n    native_adreno_job_time[0]=n+1;\n',
     '    baldur_gpu_use_note(job.owner,us);\n'
     '    baldur_job_times_note(job.fence,job.owner,stamped,start,end,job.submit_us,now,us);\n'
     '    baldur_job_took(job.fence,job.owner,job.ib_bytes,us,now>job.submit_us && job.submit_us?now-job.submit_us:us,now,job.is_ws);\n'
     '    const uint32_t n=native_adreno_job_time[0];\n    native_adreno_job_time[0]=n+1;\n'),
    ('    job->is_ws=is_ws;\n    job->write_count=0;\n',
     '    job->is_ws=is_ws;\n    baldur_job_given(value,job->owner,job->ib_bytes,job->submit_us);\n    job->write_count=0;\n'),
    # Who hung the GPU, and where in its commands (BaldurGpuHangReport.inc).
    ('IOReturn NativeAdrenoSubmit::hangCheck(bool *hung)\n',
     '#include "BaldurGpuHangReport.inc"\n'
     'IOReturn NativeAdrenoSubmit::hangCheck(bool *hung)\n'),
    ('    snapshot(fence+1,last,clock_now_?clock_now_(clock_cookie_):0,0,r);\n',
     '    const uint64_t hung_us=clock_now_?clock_now_(clock_cookie_):0;\n'
     '    snapshot(fence+1,last,hung_us,0,r);\n'
     '    if(const Job *const job=find(fence+1))\n'
     '        baldurHangReport(job->vm?job->vm:vm_,job->owner,job->queue,job->fence,job->words,job->word_count,\n'
     '                         hung_us && job->submit_us?hung_us-job->submit_us:0,r);\n'),
    # Rule 2: a job may work for 10 s as long as the status register says that it works.
    ('    if(fence!=hang_fence_) {hang_fence_=fence;progress_retries_=0;return kIOReturnSuccess;}\n'
     '    if(fence>=last || madeProgress())return kIOReturnSuccess;\n',
     '    if(baldurHangPatient()) {\n'
     '        hang_fence_=fence;\n'
     '        if(!baldurHangJudge(r,fence,last,clock_now_?clock_now_(clock_cookie_):0))return kIOReturnSuccess;\n'
     '    } else {\n'
     '        if(fence!=hang_fence_) {hang_fence_=fence;progress_retries_=0;return kIOReturnSuccess;}\n'
     '        if(fence>=last || madeProgress())return kIOReturnSuccess;\n'
     '    }\n'),
    # The first aid of a timed-out wait (translations dropped at 50 ms, the memory bus stopped at 200 ms) is for a stopped GPU. Where the command
    # processor stands says nothing during one long dispatch, the status register does.
    ('        const Job *const owner=find(next);\n'
     '        native_adreno_stall_kick[20]=moved;native_adreno_stall_kick[21]=0;\n',
     '        if(!moved && baldurHangPatient() && baldurStillWorking(stalled))moved=16;\n'
     '        const Job *const owner=find(next);\n'
     '        native_adreno_stall_kick[20]=moved;native_adreno_stall_kick[21]=0;\n'),
)


def patch(text):
    for old, new in EDITS:
        if text.count(old) != 1:
            raise SystemExit(f'NativeAdrenoSubmit.cpp changed: {old!r}')
        text = text.replace(old, new)
    return text


if __name__ == '__main__':
    Path(sys.argv[2]).write_text(patch(Path(sys.argv[1]).read_text()))
