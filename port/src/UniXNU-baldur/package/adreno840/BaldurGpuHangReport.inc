// SPDX-License-Identifier: BSD-2-Clause-Patent
// Part of NativeAdrenoSubmit.cpp, in front of hangCheck(): what the GPU was running when it hung, for the log. Read with tools/read-gpu-hang.py.
// The words of the first hangs of a start only: about 7 KB each, of a log of 1 MB.
extern "C" void proc_name(int pid,char *name,int bytes);
static unsigned baldur_hang_reports;
static void baldurHangList(const NativeAdrenoVm *vm,const char *name,uint64_t start,uint32_t size,uint32_t left,uint32_t before)
{
    static uint32_t words[544];                             // the driver is locked
    const uint32_t at=left<=size?size-left:0,first=(at>before?at-before:0)&~7u,end=at+16<size?at+16:size;
    IOLog("BALDUR GpuHang: %s 0x%llx of %u words, stands at %u\n",name,(unsigned long long)start,size,at);
    const uint32_t count=end>first?(end-first<544?end-first:544):0;
    if(!count)return;
    // As the program wrote them: its own memory has no kernel mapping, the board's readers get at it (IcelandGpuPower.cpp).
    const uint64_t from=start+4ull*first;
    if(vm->headWords(vm->handleAt(from),from,words,count)) {IOLog("BALDUR GpuHang: %s cannot be read\n",name);return;}
    for(uint32_t i=0;i<count;i+=8) {
        char line[96];int n=0;
        for(uint32_t k=i;k<count && k<i+8;++k)n+=snprintf(line+n,sizeof line-size_t(n)," %08x",words[k]);
        IOLog("BALDUR GpuHang: %s +%u:%s\n",name,first+i,line);
    }
}
static void baldurHangReport(const NativeAdrenoVm *vm,int owner,uint64_t queue,uint32_t fence,const uint32_t *ring_words,size_t ring_count,
                             uint64_t age_us,NativeAdrenoRing *ring)
{
    if(baldur_hang_reports>=16)return;
    ++baldur_hang_reports;
    char who[33]={};proc_name(owner,who,int(sizeof who));
    uint32_t cp[6]={};
    const bool read=!ring->progressState(cp);
    const uint64_t ib1=(uint64_t)cp[1]<<32|cp[0],ib2=(uint64_t)cp[3]<<32|cp[2];
    uint32_t lists=0,size1=0;
    for(size_t i=0;i+3<ring_count;++i)if(indirectBuffer(ring_words[i])) {
        ++lists;
        if((((uint64_t)ring_words[i+2]<<32)|ring_words[i+1])==ib1)size1=ring_words[i+3]&0xfffffu;
        i+=3;
    }
    IOLog("BALDUR GpuHang: fence %u is of process %d (%s), queue 0x%llx, %u command lists, given %llu ms ago\n",fence,owner,who,
          (unsigned long long)queue,lists,(unsigned long long)(age_us/1000u));
    if(!read || baldur_hang_reports>3)return;
    if(size1)baldurHangList(vm,"ib1",ib1,size1,cp[4],256);
    else IOLog("BALDUR GpuHang: ib1 0x%llx is none of its lists\n",(unsigned long long)ib1);
    // snapshot() has just looked for the packet that calls this second list (findIb2): its fourth word is the size.
    if(native_adreno_stall_find[0])baldurHangList(vm,"ib2",ib2,native_adreno_stall_find[10]&0xfffffu,cp[5],512);
}
