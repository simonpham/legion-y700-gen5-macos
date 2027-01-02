#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""baldur_adreno_memory.py IN OUT: upstream's NativeAdrenoMemory.cpp as this board builds it. The kernel's build (build-baldur-adreno840.py) and the
tests on the Mac (package/adreno840/tests/driver.sh) both take it from here, so what is tested is what runs.

A program's page is 16 KiB (kernel patch 0153), the kernel's and the GPU's 4 KiB. What a program maps is whole pages of its own: a buffer that
ends inside one has memory of its own, zero-filled, up to the page's end. The GPU still sees only the bytes that were asked for."""
import sys
from pathlib import Path

EDITS = (
    ('    const size_t cpu=NativeAdrenoCpuPageBytes();\n'
     '    if((cpu!=4096 && cpu!=16384) || !bytes || bytes>SIZE_MAX-(cpu-1))return 0;\n'
     '    return (bytes+cpu-1)&~(cpu-1);\n',
     '    const size_t cpu=NativeAdrenoCpuPageBytes(),page=16384;   /* a program\'s page, whatever the kernel\'s is */\n'
     '    if((cpu!=4096 && cpu!=16384) || !bytes || bytes>SIZE_MAX-(page-1))return 0;\n'
     '    return (bytes+page-1)&~(page-1);\n'),
    # The pool gives the whole of it too: a client's view describes the grant's runs.
    ('        if(NativeAdrenoPoolAllocate(bytes,UINT64_C(1)<<bits,write_combined,&grant)==kIOReturnSuccess) {\n',
     '        if(NativeAdrenoPoolAllocate(backing,UINT64_C(1)<<bits,write_combined,&grant)==kIOReturnSuccess) {\n'),
    ('    } else if(prepared || NativeAdrenoPoolAllocate(bytes,UINT64_C(1)<<bits,write_combined,&grant_)!=kIOReturnSuccess) {\n',
     '    } else if(prepared || NativeAdrenoPoolAllocate(backing,UINT64_C(1)<<bits,write_combined,&grant_)!=kIOReturnSuccess) {\n'),
    ('    if(!grant->count || grant->bytes!=bytes)return kIOReturnUnsupported;\n'
     '    span_capacity_=grant->count;\n'
     '    spans_=IONewData(NativeAdrenoPhysicalSpan,span_capacity_);\n'
     '    if(!spans_)return kIOReturnNoMemory;\n',
     '    const size_t backing=backingAllocationBytes(bytes);\n'
     '    if(!grant->count || !backing || grant->bytes!=backing)return kIOReturnUnsupported;\n'
     '    span_capacity_=grant->count;\n'
     '    spans_=IONewData(NativeAdrenoPhysicalSpan,span_capacity_);\n'
     '    if(backing!=bytes)backing_spans_=IONewData(NativeAdrenoPhysicalSpan,span_capacity_);\n'
     '    if(!spans_ || (backing!=bytes && !backing_spans_))return kIOReturnNoMemory;\n'),
    ('        if(!run.physical || !run.bytes || ((run.physical|run.bytes)&4095) || run.bytes>bytes-offset || run.physical>=limit ||\n'
     '            run.bytes>limit-run.physical)return kIOReturnUnsupported;\n'
     '        spans_[span_count_++]={offset,run.physical,run.bytes};\n'
     '        offset+=run.bytes;\n'
     '    }\n'
     '    return offset==bytes?kIOReturnSuccess:kIOReturnUnsupported;\n',
     '        if(!run.physical || !run.bytes || ((run.physical|run.bytes)&4095) || run.bytes>backing-offset || run.physical>=limit ||\n'
     '            run.bytes>limit-run.physical)return kIOReturnUnsupported;\n'
     '        if(backing_spans_)backing_spans_[backing_span_count_++]={offset,run.physical,run.bytes};\n'
     '        if(offset<bytes)spans_[span_count_++]={offset,run.physical,run.bytes<bytes-offset?run.bytes:bytes-offset};\n'
     '        offset+=run.bytes;\n'
     '    }\n'
     '    return offset==backing?kIOReturnSuccess:kIOReturnUnsupported;\n'),
    ('            if(spans_)IODeleteData(spans_,NativeAdrenoPhysicalSpan,span_capacity_);\n'
     '            spans_=nullptr;span_count_=span_capacity_=0;\n',
     '            if(spans_)IODeleteData(spans_,NativeAdrenoPhysicalSpan,span_capacity_);\n'
     '            if(backing_spans_)IODeleteData(backing_spans_,NativeAdrenoPhysicalSpan,span_capacity_);\n'
     '            spans_=backing_spans_=nullptr;span_count_=backing_span_count_=span_capacity_=0;\n'),
)

# NativeAdrenoPublish.cpp: what it gives to programs itself.
PUBLISH_EDITS = (
    # A view made of the buffer's pages holds all of them.
    ('        const size_t count=backing->spanCount();\n', '        const size_t count=backing->backingSpanCount();\n'),
    ('                for(size_t i=0;i<count;++i)ranges[i]={backing->spans()[i].physical,backing->spans()[i].bytes};\n',
     '                for(size_t i=0;i<count;++i)ranges[i]={backing->backingSpans()[i].physical,backing->backingSpans()[i].bytes};\n'),
    # A program sees a whole page of its own around each: nothing else of the kernel's may be on it.
    ('        const size_t mailboxBytes=NativeAdrenoCpuPageBytes();\n', '        const size_t mailboxBytes=16384;\n'),
    ('            const size_t statusPageBytes=NativeAdrenoCpuPageBytes();\n', '            const size_t statusPageBytes=16384;\n'),
)


def patch(text, edits=EDITS, name='NativeAdrenoMemory.cpp'):
    for old, new in edits:
        if text.count(old) != 1:
            raise SystemExit(f'{name} changed: {old!r}')
        text = text.replace(old, new)
    return text


if __name__ == '__main__':
    Path(sys.argv[2]).write_text(patch(Path(sys.argv[1]).read_text()))
