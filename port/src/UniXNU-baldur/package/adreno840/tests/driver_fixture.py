# SPDX-License-Identifier: MIT
"""driver_fixture.py OUT ADRENO740 KITS: for driver.sh, upstream's XnuMemoryFixture.h with a memory descriptor that can also be
retained and made from a physical address, and empty stand-ins for the kernel headers the driver's sources name."""
import re, sys
from pathlib import Path
out, adreno, kits = map(Path, sys.argv[1:])
for f in [*adreno.glob('*.h'), *adreno.glob('*.cpp'), *kits.rglob('*.h')]:
    for name in re.findall(r'#\s*include\s*<((?:IOKit|kern|libkern|mach|vm|pexpert|machine|arm|arm64|os)/[^>]+|sys/sysctl.h)>', f.read_text(errors='replace')):
        (out / 'stub' / name).parent.mkdir(parents=True, exist_ok=True)
        (out / 'stub' / name).write_text('/* a stand-in: XnuMemoryFixture.h has what the test needs */\n')
s=(adreno/'tests/XnuMemoryFixture.h').read_text(); i=s.rindex('class IOMemoryDescriptor {'); h,t=s[:i],s[i:]
for a,b in (('class IOMemoryDescriptor {\npublic:','''using IOPhysicalAddress=uint64_t;
#include <cstdio>
void testLog(const char *format,...);   // driver_bench.h: what the driver writes with IOLog
#define IOLog testLog
constexpr IOReturn kIOReturnAborted=IOReturn(0xe00002eb);
class OSObject {public: virtual ~OSObject() {}};
#define OSDynamicCast(type,object) dynamic_cast<type *>(object)
class IOMemoryDescriptor : public OSObject {
public:
    unsigned retains=1,wired=0;bool straight=false;
    void retain() {++retains;}
    static IOMemoryDescriptor *withPhysicalAddress(IOPhysicalAddress at,uint64_t bytes,unsigned) {
        auto *d=new IOMemoryDescriptor;d->bytes=bytes;d->physical_base=at;d->straight=true;++fixture.imports_live;return d;
    }'''),
 ('IOReturn prepare() {++fixture.prepared;','IOReturn prepare() {++fixture.prepared;if(!fixture.prepare_fail)++wired;'),
 ('IOReturn complete() {++fixture.completed;','IOReturn complete() {++fixture.completed;--wired;'),
 ('void release() {--fixture.imports_live;delete this;}','void release() {if(--retains)return;--fixture.imports_live;delete this;}'),
 ('*length=4096;\n        if(fixture.self_alias','*length=straight?bytes-offset:4096;\n        if(fixture.self_alias'),
 ('return physical_base+2*offset;','return physical_base+(straight?1:2)*offset;')):
    assert t.count(a)==1,a; t=t.replace(a,b)
(out/'XnuMemoryFixture.h').write_text(h+t)
