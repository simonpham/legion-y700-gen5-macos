// SPDX-License-Identifier: BSD-2-Clause-Patent
// Part of NativeAdrenoSubmit.cpp (scripts/baldur_adreno_submit.py puts it there): the hang rule at work, and the fences a restart threw away.
#include "BaldurGpuHang.h"
#include "GpuProgress.h"
extern "C" {
void (*native_adreno_board_job)(bool comes);                 // the board, around the hand-in of each job (IcelandGpuPower.cpp)
void (*native_adreno_board_counts)(bgh_counts *out);        // the board reads the chip's counters
volatile uint32_t baldur_gpu_hang_rule;                     // BGH_MODE_OLD, _BUSY or _STILL (GpuClock.cpp)
}
struct BaldurBoardJob {
    void (*const tell)(bool);
    BaldurBoardJob():tell(native_adreno_board_job) {if(tell)tell(true);}
    ~BaldurBoardJob() {if(tell)tell(false);}
    BaldurBoardJob(const BaldurBoardJob &)=delete;
    BaldurBoardJob &operator=(const BaldurBoardJob &)=delete;
};
static uint32_t baldur_lost_fences[256];                    // wait() answers kIOReturnAborted for them
static unsigned baldur_lost_next,baldur_lost_count;
static uint64_t baldur_hang_ask_until;
static bgh_state baldur_hang;
static unsigned baldur_hang_lines;

static bool baldurFenceLost(uint32_t fence)
{
    for(unsigned i=0;i<baldur_lost_count;++i)if(baldur_lost_fences[i]==fence)return true;
    return false;
}
static void baldurNoteLostFence(uint32_t fence,uint64_t now)
{
    // The ring passes a lost job as if it had run. Whoever only looks at the shared status page would believe that, so for a while the page sends
    // everybody to the kernel, where wait() knows better.
    baldur_hang_ask_until=now?now+BGH_ASK_US:~0ull;
    if(!fence || baldurFenceLost(fence))return;
    baldur_lost_fences[baldur_lost_next]=fence;
    baldur_lost_next=(baldur_lost_next+1)%(sizeof baldur_lost_fences/sizeof baldur_lost_fences[0]);
    if(baldur_lost_count<sizeof baldur_lost_fences/sizeof baldur_lost_fences[0])++baldur_lost_count;
}
extern "C" bool baldur_gpu_hang_ask(uint64_t now_us) {return baldur_hang_ask_until && now_us<baldur_hang_ask_until;}     // publishSharedStatus, driver locked

static bool baldurHangPatient() {return baldur_gpu_hang_rule>=BGH_MODE_BUSY;}
static bool baldurStillWorking(NativeAdrenoRing *ring)
{
    uint32_t words[NativeAdrenoRingStallWords]={};
    return !ring->stallState(words) && (words[0]&BGH_STATUS_WORKING);
}
// True: the job after `fence` is a hang. The words are the ones madeProgress() compares, and RBBM_STATUS.
static bool baldurHangJudge(NativeAdrenoRing *ring,uint32_t fence,uint32_t last,uint64_t now)
{
    char ran[400];
    if(baldur_hang.armed && fence!=baldur_hang.fence && baldur_hang.old_rule && baldur_hang_lines<64) {
        ++baldur_hang_lines;
        baldur_gpu_progress::tell(baldur_hang,ran,sizeof ran,snprintf);
        IOLog("BALDUR GpuHang: fence %u finished after more than %u ms, %u of %u looks saw it work (status 0x%08x); the old rule would have restarted the GPU; %s\n",
              baldur_hang.fence+1u,unsigned((baldur_hang.now_us-baldur_hang.armed_us)/1000u),baldur_hang.working,baldur_hang.looks,baldur_hang.status,ran);
    }
    if(fence>=last) {bgh_rest(&baldur_hang);return false;}
    uint32_t cp[BGH_CP_WORDS]={},words[NativeAdrenoRingStallWords]={};
    const bool read=!ring->progressState(cp) && !ring->bvProgressState(cp+6) && !ring->stallState(words);
    if(!read)for(uint32_t &word:cp)word=0;
    bgh_counts counts={};
    if(native_adreno_board_counts)native_adreno_board_counts(&counts);
    else counts.unread="the board has none";
    const bgh_verdict verdict=bgh_look(&baldur_hang,baldur_gpu_hang_rule,now,fence,cp,read?words[0]:0,&counts);
    if(verdict==BGH_GO_ON)return false;
    baldur_gpu_progress::tell(baldur_hang,ran,sizeof ran,snprintf);
    IOLog("BALDUR GpuHang: fence %u hangs: %s, %u ms after the first look, %u of %u looks saw it work, %u saw the CP move (status 0x%08x); %s\n",
          fence+1u,verdict==BGH_HUNG_IDLE?"nothing works any more":verdict==BGH_HUNG_STILL?"it says that it works, and nothing runs in it":"it has worked too long",
          unsigned((baldur_hang.now_us-baldur_hang.armed_us)/1000u),baldur_hang.working,baldur_hang.looks,baldur_hang.retries,baldur_hang.status,ran);
    bgh_rest(&baldur_hang);
    return true;
}
