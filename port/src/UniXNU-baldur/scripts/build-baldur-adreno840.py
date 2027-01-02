#!/usr/bin/env python3
"""Build pure UniXNU Adreno 840 (SM8850P) kernel GPU driver archive for TB323FU macOS 27.3 (26C5035r, arm64e).

Produces build/adreno740/libAdreno740.a consumed by build-xnu-4k-baseline.sh when CONFIG_XNU_NATIVE_ADRENO=y.
Uses ONLY clean upstream UniXNU kits (ArmSmmu4K, AdrenoFirmware, AdrenoPM4), drivers/Adreno740 core,
staged AGXAccelerator bound against IOGraphicsFamily IOAccelerator (26C5035r), A8XX register overrides,
and verified TB323FU gen80200 firmware blobs.
"""
import argparse
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import baldur_adreno_memory  # noqa: E402
import baldur_adreno_submit  # noqa: E402
from baldur_archive_util import macos_build, surface_calls  # noqa: E402

DEVICE_DEFAULT = Path(__file__).resolve().parents[1]

EXPECTED_FIRMWARE = {
    'iceland_gmu_firmware': ('gen80200_gmu.bin', '06f4484fa06f91638aa4ae2412051bcddffdad69a7e2f83849c72412e6daa44d'),
    'iceland_sqe_firmware': ('gen80200_sqe.fw', 'e2d4e74282f50e40788b83b9ba4a5f5894c7975ed356c03a0161372d78f12932'),
    'iceland_aqe_firmware': ('gen80200_aqe.fw', 'ed7916ca84e663d63fa94b0d40cc8c222e362e6cff860c539a8cca30d3721b68'),
    # Signed by Lenovo anew for every Android build, and authenticated by TrustZone when it is loaded. Known: international 18.0.12.187, Chinese 2.0.12.043.
    'iceland_zap_firmware': ('gen80200_zap.mbn', '0120eb61170b3323109e210fecd93c21be5bf1df2a873759b52bcb993f2cbfe1',
                             'a2c5c9159e30ce7267997a47d6221e136711cfad43829d228b3401b23cc84a35'),
}


def require(cond, msg):
    if not cond:
        raise SystemExit(f'FATAL: {msg}')


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(cmd, **kw):
    res = subprocess.run([str(x) for x in cmd], text=True,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **kw)
    if res.returncode != 0:
        raise SystemExit(f'Command failed ({res.returncode}): {cmd}\n{res.stdout[-5000:]}')
    return res.stdout


def globalize_macho_symbol(obj_path: Path, sym_name: str):
    data = bytearray(obj_path.read_bytes())
    magic, _, _, _, ncmds, _, _, _ = struct.unpack_from('<8I', data, 0)
    require(magic == 0xfeedfacf, f'Not 64-bit Mach-O: {obj_path}')
    off = 32
    symtab_off = dysymtab_off = None
    sections = []
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from('<II', data, off)
        if cmd == 0x19:
            nsects = struct.unpack_from('<I', data, off + 64)[0]
            sect_off = off + 72
            for _ in range(nsects):
                reloff, nreloc = struct.unpack_from('<II', data, sect_off + 56)
                sections.append((reloff, nreloc))
                sect_off += 80
        elif cmd == 0x02:
            symtab_off = off
        elif cmd == 0x0b:
            dysymtab_off = off
        off += cmdsize
    require(symtab_off is not None, f'No LC_SYMTAB in {obj_path}')
    symoff, nsyms, stroff, strsize = struct.unpack_from('<4I', data, symtab_off + 8)
    target_idx = None
    for i in range(nsyms):
        n_strx, n_type, _, _, _ = struct.unpack_from('<IBBHQ', data, symoff + i * 16)
        end = data.find(b'\0', stroff + n_strx, stroff + strsize)
        name = data[stroff + n_strx:end].decode('ascii', 'replace')
        if name == sym_name:
            target_idx = i
            data[symoff + i * 16 + 4] = n_type | 0x01
            break
    require(target_idx is not None, f'Symbol {sym_name} not found in {obj_path}')
    if dysymtab_off is not None:
        ilocalsym, nlocalsym, iextdefsym, nextdefsym = struct.unpack_from('<4I', data, dysymtab_off + 8)
        if ilocalsym <= target_idx < ilocalsym + nlocalsym and iextdefsym == ilocalsym + nlocalsym:
            swap_idx = ilocalsym + nlocalsym - 1
            if target_idx != swap_idx:
                a_off = symoff + target_idx * 16
                b_off = symoff + swap_idx * 16
                tmp = bytes(data[a_off:a_off + 16])
                data[a_off:a_off + 16] = data[b_off:b_off + 16]
                data[b_off:b_off + 16] = tmp
                for reloff, nreloc in sections:
                    for r in range(nreloc):
                        ro = reloff + r * 8
                        _, info = struct.unpack_from('<II', data, ro)
                        if (info >> 27) & 1:
                            snum = info & 0xffffff
                            if snum == target_idx:
                                struct.pack_into('<I', data, ro + 4, (info & ~0xffffff) | swap_idx)
                            elif snum == swap_idx:
                                struct.pack_into('<I', data, ro + 4, (info & ~0xffffff) | target_idx)
            struct.pack_into('<4I', data, dysymtab_off + 8, ilocalsym, nlocalsym - 1, iextdefsym - 1, nextdefsym + 1)
    obj_path.write_bytes(data)


def make_late(objcopy: str, src_o: Path, late_o: Path, src_filename: str):
    run([objcopy, '--remove-section=__DATA,__mod_init_func', str(src_o), str(late_o)])
    globalize_macho_symbol(late_o, f'__GLOBAL__sub_I_{src_filename}')


def macho(data: bytes):
    magic, cpu, _, _, count = struct.unpack_from('<5I', data)
    require(magic == 0xfeedfacf and cpu == 0x100000c, 'arm64 Mach-O object expected')
    commands, segments, offset = [], [], 32
    for _ in range(count):
        command, size = struct.unpack_from('<2I', data, offset)
        commands.append((command, offset, size))
        if command == 0x19:
            nsects = struct.unpack_from('<I', data, offset + 64)[0]
            sections = []
            for i in range(nsects):
                at = offset + 72 + 80 * i
                va, length, fileoff = struct.unpack_from('<QQI', data, at + 32)
                sections.append({'name': data[at:at + 16].rstrip(b'\0').decode(),
                                 'va': va, 'size': length, 'fileoff': fileoff, 'command_offset': at})
            segments.append({'sections': sections})
        offset += size
    return {'commands': commands, 'segments': segments}


def object_symbols(data: bytes):
    st = next(p for c, p, _ in macho(data)['commands'] if c == 2)
    sy, count, strings, _ = struct.unpack_from('<4I', data, st + 8)
    found = []
    for i in range(count):
        ix, kind, _, _, va = struct.unpack_from('<IBBHQ', data, sy + i * 16)
        found.append((data[strings + ix:data.index(b'\0', strings + ix)].decode(), va, kind))
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tree', type=Path, default=Path.cwd())
    parser.add_argument('--device', type=Path, default=Path(os.environ.get('UNIXNU_DEVICE', str(DEVICE_DEFAULT))))
    args = parser.parse_args()

    tree = args.tree.resolve()
    device = args.device.resolve()
    unixnu = Path(os.environ.get('UNIXNU_ROOT', str(device.parent / 'UniXNU'))).resolve()
    macos = macos_build()
    a840_dir = device / 'package/adreno840'

    def locate(rel: str) -> Path:
        p = tree / rel
        return p if p.exists() else (unixnu / rel)

    adreno_dir = locate('drivers/Adreno740')
    metal_dir = locate('drivers/AdrenoMetal')
    smmu_dir = locate('kits/ArmSmmu4K')
    fw_kit_dir = locate('kits/AdrenoFirmware')
    pm4_dir = locate('kits/AdrenoPM4')
    default_fw_dir = device.parents[1] / 'inputs/gpu-fw'
    fw_dir = Path(os.environ.get('BALDUR_GPU_FW_DIR', str(default_fw_dir)))

    # baldur (gpu-power): BALDUR_GPU_OUT lets a side branch build into its own folder instead of the shared tree.
    out = Path(os.environ.get('BALDUR_GPU_OUT', str(tree / 'build/adreno740')))
    objs_dir = out / 'objs'
    objs_dir.mkdir(parents=True, exist_ok=True)

    objcopy = next(p for p in ('/opt/homebrew/opt/llvm/bin/llvm-objcopy', shutil.which('llvm-objcopy') or '') if p and Path(p).exists())
    recipe_path = tree / 'build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/iokit/DEVELOPMENT/IOPlatformExpert.cpo.json'
    rec = json.loads(recipe_path.read_text().strip().rstrip(','))

    clang_bin = rec['arguments'][0]
    asm_base = [clang_bin]
    for idx, tok in enumerate(rec['arguments']):
        if tok in ('-target', '-isysroot', '-arch') and idx + 1 < len(rec['arguments']):
            asm_base += [tok, rec['arguments'][idx + 1]]
        elif tok.startswith('--target='):
            asm_base.append(tok)

    common_includes = (
        '-I', str(a840_dir),
        '-I', str(adreno_dir),
        '-I', str(smmu_dir),
        '-I', str(fw_kit_dir),
        '-I', str(pm4_dir),
        '-I', str(metal_dir),
        '-I', str(tree / '.cache/xnu-work/osfmk'),
    )

    def compile_cpp(src: Path, dst: Path, extra=()):
        cmd, argv, i = [], rec['arguments'], 0
        while i < len(argv):
            val = argv[i]
            if val == rec['file']:
                cmd.append(str(src))
            elif val == '-o':
                cmd += ['-o', str(dst)]
                i += 1
            elif val in ('-MF', '-MT', '-MQ', '-MJ'):
                i += 1
            elif val in ('-MD', '-MMD', '-MP'):
                pass
            elif val == '-Xclang' and argv[i + 1].startswith('-W'):
                i += 1
            elif not val.startswith('-W'):
                cmd.append(val)
            i += 1
        cmd += ['-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter', '-Wno-unnecessary-virtual-specifier',
                '-Wno-c99-designator', '-Wno-reorder-init-list', '-Wno-deprecated-enum-enum-conversion',
                '-Wno-missing-designated-field-initializers', '-Wno-overloaded-virtual',
                *common_includes, *extra]
        run(cmd, cwd=rec['directory'])

    def compile_c(src: Path, dst: Path, extra=()):
        cmd, argv, i = [], rec['arguments'], 0
        while i < len(argv):
            val = argv[i]
            if val == rec['file']:
                cmd += ['-x', 'c', str(src)]
            elif val == '-o':
                cmd += ['-o', str(dst)]
                i += 1
            elif val in ('-MF', '-MT', '-MQ', '-MJ', '-x'):
                i += 1
            elif val == '-mllvm' and i + 1 < len(argv) and 'global-dtor' in argv[i + 1]:
                i += 1
            # -mkernel stays: it makes C sign function pointers with their type as C++ does. Without it the first register access through
            # ArmSmmu4KIo was a PAC failure panic (m3-log18); tools/check-pac.py finds such objects.
            elif val in ('-xc++', '--driver-mode=g++', '-MD', '-MMD', '-MP', '-fno-rtti', '-fno-exceptions',
                         '-fapple-kext', '-fno-use-cxa-atexit', '-fsized-deallocation',
                         '-fc++-static-destructors=none') or val.startswith('-std=') or val.startswith('-stdlib='):
                pass
            elif val == '-Xclang' and (argv[i + 1].startswith('-W') or 'c++' in argv[i + 1]):
                i += 1
            elif not val.startswith('-W'):
                cmd.append(val)
            i += 1
        cmd += ['-std=gnu11', '-ffreestanding', '-fno-builtin', '-Wall', '-Wextra', '-Werror',
                '-Wno-unused-parameter', '-Wno-unused-command-line-argument', *common_includes, *extra]
        run(cmd, cwd=rec['directory'])

    def assemble(src_s: Path, dst_o: Path):
        run([*asm_base, '-c', str(src_s), '-o', str(dst_o)])

    objects = []

    # 1. Embed verified TB323FU gen80200 GPU firmware blobs
    fw_asm = ['\t.section __DATA,__const\n']
    for sym, (fname, *known) in EXPECTED_FIRMWARE.items():
        fpath = fw_dir / fname
        require(fpath.is_file(), f'Missing GPU firmware: {fpath}')
        actual = sha(fpath)
        require(actual in known, f'{fname} is not one of the {len(known)} known files: {actual}. If it comes from YOUR tablet by tools/pull-firmware.sh, '
                                 f'its Android is another one: add this number to EXPECTED_FIRMWARE in {Path(__file__).name}')
        size = fpath.stat().st_size
        fw_asm.append(
            f'\t.p2align 4\n'
            f'\t.globl _{sym}\n'
            f'_{sym}:\n'
            f'\t.incbin "{fpath}"\n'
            f'\t.p2align 3\n'
            f'\t.globl _{sym}_size\n'
            f'_{sym}_size:\n'
            f'\t.quad {size}\n'
        )
    fw_s = objs_dir / 'iceland_gpu_firmware.S'
    fw_o = objs_dir / 'iceland_gpu_firmware.o'
    fw_s.write_text(''.join(fw_asm))
    assemble(fw_s, fw_o)
    objects.append(fw_o)

    # 2. Compile upstream UniXNU C kits (ArmSmmu4K, AdrenoFirmware, AdrenoPM4)
    c_sources = [
        smmu_dir / 'ArmSmmu4K.c',
        smmu_dir / 'ArmSmmu4KAudit.c',
        smmu_dir / 'ArmSmmu4KContext.c',
        smmu_dir / 'ArmSmmu4KLive.c',
        smmu_dir / 'ArmSmmu4KMmio.c',
        smmu_dir / 'ArmSmmu4KProgram.c',
        smmu_dir / 'ArmSmmu4KStreams.c',
        smmu_dir / 'ArmSmmu4KTableMemory.c',
        fw_kit_dir / 'AdrenoFirmware.c',
        fw_kit_dir / 'AdrenoHfi.c',
        pm4_dir / 'AdrenoPM4.c',
        a840_dir / 'IcelandCmdDb.c',
        a840_dir / 'IcelandGmu.c',
        a840_dir / 'IcelandHfi.c',
        a840_dir / 'BaldurGpuDefaults.c',
    ]
    for src in c_sources:
        dst = objs_dir / (src.stem + '.o')
        compile_c(src, dst)
        objects.append(dst)

    # 3. Compile upstream UniXNU Adreno740 runtime + A8XX overrides + IcelandGpuPower
    cpp_sources = [
        adreno_dir / 'NativeAdrenoCpu.cpp',
        adreno_dir / 'NativeAdrenoGmuContext.cpp',
        adreno_dir / 'NativeAdrenoGmuMemory.cpp',
        adreno_dir / 'NativeAdrenoMemory.cpp',
        adreno_dir / 'NativeAdrenoPool.cpp',
        adreno_dir / 'NativeAdrenoSmmuContext.cpp',
        adreno_dir / 'NativeAdrenoSmmuMemory.cpp',
        adreno_dir / 'NativeAdrenoVm.cpp',
        adreno_dir / 'NativeAdrenoSubmit.cpp',
        adreno_dir / 'NativeAdrenoPreempt.cpp',
        adreno_dir / 'NativeAdrenoUserClient.cpp',
        adreno_dir / 'NativeAdrenoPublish.cpp',
        a840_dir / 'NativeAdrenoGpuContext.cpp',
        a840_dir / 'NativeAdrenoCpInit.cpp',
        a840_dir / 'NativeAdrenoIrq.cpp',
        a840_dir / 'NativeAdrenoTimer.cpp',
        a840_dir / 'NativeAdrenoRing.cpp',
        a840_dir / 'IcelandGpuPower.cpp',
        a840_dir / 'GpuCalls.cpp',
        a840_dir / 'GpuClock.cpp',
        a840_dir / 'GpuUse.cpp',
        a840_dir / 'JobTimes.cpp',
        a840_dir / 'GpuFree.cpp',
    ]
    # A connection the driver refuses stayed attached to the accelerator for ever: a restart then waited 30 s for it (m3-log19).
    publish = (adreno_dir / 'NativeAdrenoPublish.cpp').read_text()
    for old, count in (('    if(type!=NativeAdrenoPluginOpenType) {\n        connection->release();\n', 1),
                       ('    if(refusal) {\n        connection->release();\n', 1)):
        require(publish.count(old) == count, f'NativeAdrenoPublish.cpp changed: {old!r}')
        publish = publish.replace(old, old.replace('        connection->release();\n',
            '        if(attach_state==1) {connection->stop(provider);connection->detach(provider);}\n        connection->release();\n'))
    # The pages of a freed buffer go back on another thread (GpuFree.cpp).
    for old, new in (('        if(freed.held()) {native_adreno_freed_outside=native_adreno_freed_outside+1;NativeAdrenoMemory::discardSystem(&freed);}\n',
                      '        if(freed.held()) {native_adreno_freed_outside=native_adreno_freed_outside+1;if(!baldur_gpu_free_later(&freed))NativeAdrenoMemory::discardSystem(&freed);}\n'),
                     ('extern "C" {volatile uint32_t native_adreno_freed_outside;}\n',
                      'extern "C" {volatile uint32_t native_adreno_freed_outside;bool baldur_gpu_free_later(NativeAdrenoSystemPages *);}\n')):
        require(publish.count(old) == 1, f'NativeAdrenoPublish.cpp changed: {old!r}')
        publish = publish.replace(old, new)
    # A program that ends while its job hangs: only the hang check ends that job, and it needs the driver's lock, which clientClose held for the 2 s
    # it waited. So the wait always failed, the program's buffers and address space stayed until the next start, and nobody could submit meanwhile.
    for old, new in (('IOReturn AGXDeviceUserClient::clientClose()\n',
                      '/* The driver\'s lock is held on entry and on return, and let go of between short waits: the hang check and everyone\'s submissions go on. */\n'
                      'static IOReturn closeClient(NativeAdrenoUserClient *core,NativeAdrenoVm *vm,const bool &live)\n'
                      '{\n'
                      '    enum : uint32_t {PieceUs=20000,GiveUpUs=10000000};\n'
                      '    const uint64_t begun=g.clock.now_us(g.clock.cookie);\n'
                      '    bool released=false;\n'
                      '    for(;;) {\n'
                      '        IOReturn status=released?kIOReturnSuccess:core->releaseAll(&g.clock,PieceUs);\n'
                      '        released=!status;\n'
                      '        /* The address space goes once the GPU no longer runs it: idle, and the kernel table back in the bank if it was installed. */\n'
                      '        if(released && vm)status=g.submit->forgetVm(vm,&g.clock,PieceUs);\n'
                      '        if(status!=kIOReturnTimeout || g.clock.now_us(g.clock.cookie)-begun>=GiveUpUs)return status;\n'
                      '        IOLockUnlock(g.lock);IOSleep(2);IOLockLock(g.lock);\n'
                      '        waitRetireIdleLocked();\n'
                      '        if(!live)return kIOReturnNotReady;   /* closed by another call meanwhile */\n'
                      '    }\n'
                      '}\n'
                      'IOReturn AGXDeviceUserClient::clientClose()\n'),
                     ('        status=core_->releaseAll(&g.clock,2000000);\n'
                      '        /* The address space goes once the GPU no longer runs it: idle, and the kernel table back in the bank if it was installed. */\n'
                      '        if(!status && space_)status=g.submit->forgetVm(space_->vm(),&g.clock,2000000);\n',
                      '        status=closeClient(core_,space_?space_->vm():nullptr,live_);\n')):
        require(publish.count(old) == 1, f'NativeAdrenoPublish.cpp changed: {old!r}')
        publish = publish.replace(old, new)
    # After a restart threw work away, the shared status page sends everybody to the kernel, which knows whose it was (BaldurGpuHang.inc).
    for old, new in (('    if(poisoned)flags|=NativeAdrenoStatusPoisoned;\n',
                      '    if(poisoned || baldur_gpu_hang_ask(g.clock.now_us?g.clock.now_us(g.clock.cookie):0))flags|=NativeAdrenoStatusPoisoned;\n'),
                     ('static void publishSharedStatus()\n',
                      'extern "C" bool baldur_gpu_hang_ask(uint64_t now_us);\nstatic void publishSharedStatus()\n')):
        require(publish.count(old) == 1, f'NativeAdrenoPublish.cpp changed: {old!r}')
        publish = publish.replace(old, new)
    # While the next restart has to wait, nobody looks for a hang: one found then would be refused its restart, and that loses the GPU.
    for old, new in (('        const IOReturn checked=g.submit?g.submit->hangCheck(&hung):kIOReturnSuccess;\n',
                      '        const IOReturn checked=g.submit && !baldur_gpu_restart_waits()?g.submit->hangCheck(&hung):kIOReturnSuccess;\n'),
                     ('static void nativeAdrenoHangcheck(void *,wait_result_t)\n',
                      'extern "C" bool baldur_gpu_restart_waits(void);\nstatic void nativeAdrenoHangcheck(void *,wait_result_t)\n')):
        require(publish.count(old) == 1, f'NativeAdrenoPublish.cpp changed: {old!r}')
        publish = publish.replace(old, new)
    # Who uses the GPU and how much, where Activity Monitor looks for it: worked out by GpuUse.cpp when somebody reads the two keys. A program that asks for
    # one key comes in by its name (IOUserClient.cpp, IOCopyPropertyCompatible), one that asks for all of them, as ioreg, by serializeProperties.
    tells = ('extern "C" {void baldur_gpu_use_tell(IORegistryEntry *);void baldur_gpu_use_tell_program(IORegistryEntry *,int32_t);'
             'void baldur_gpu_use_forget(const void *,int32_t);}\n')
    # Activity Monitor (SafeEjectGPU.framework) takes a connection for a program's only if its class descends from this one. It is IOGPUFamily's, which is not on
    # this kernel: the driver brings it itself, empty. A macOS that loads IOGPUFamily would refuse the second class of that name.
    parent = 'class IOGPUDeviceUserClient : public IOUserClient {\n    OSDeclareAbstractStructors(IOGPUDeviceUserClient)\n};\n'
    for old, new in (('class AGXDeviceUserClient : public IOUserClient {\n', tells + parent + 'class AGXDeviceUserClient : public IOGPUDeviceUserClient {\n'),
                     ('OSDefineMetaClassAndStructors(AGXDeviceUserClient,IOUserClient)\n',
                      'OSDefineMetaClassAndAbstractStructors(IOGPUDeviceUserClient,IOUserClient)\n'
                      'OSDefineMetaClassAndStructors(AGXDeviceUserClient,IOGPUDeviceUserClient)\n'),
                     ('    void free() APPLE_KEXT_OVERRIDE;\n    IOReturn clientMemoryForType(',
                      '    void free() APPLE_KEXT_OVERRIDE;\n    using IORegistryEntry::copyProperty;\n'
                      '    OSObject *copyProperty(const char *key) const APPLE_KEXT_OVERRIDE;\n'
                      '    bool serializeProperties(OSSerialize *s) const APPLE_KEXT_OVERRIDE;\n    IOReturn clientMemoryForType('),
                     ('void AGXDeviceUserClient::free()\n{\n',
                      'OSObject *AGXDeviceUserClient::copyProperty(const char *key) const\n{\n'
                      '    if(key && !strcmp(key,"AppUsage"))baldur_gpu_use_tell_program(const_cast<AGXDeviceUserClient *>(this),pid_);\n'
                      '    return IOUserClient::copyProperty(key);\n}\n'
                      'bool AGXDeviceUserClient::serializeProperties(OSSerialize *s) const\n{\n'
                      '    baldur_gpu_use_tell_program(const_cast<AGXDeviceUserClient *>(this),pid_);\n'
                      '    return IOUserClient::serializeProperties(s);\n}\n'
                      'void AGXDeviceUserClient::free()\n{\n    baldur_gpu_use_forget(this,pid_);\n')):
        require(publish.count(old) == 1, f'NativeAdrenoPublish.cpp changed: {old!r}')
        publish = publish.replace(old, new)
    # A program's job waits until the GPU has almost run out of work, so WindowServer's never stands behind many (JobOrder.h).
    for old, new in (('static IOReturn dispatchWithScanoutWait(', '#include "BaldurJobOrder.inc"\n#include "BaldurSurfaceWrites.inc"\nstatic IOReturn dispatchWithScanoutWait('),
                     # The surfaces a job writes, so that IOSurfaceLock waits for it (SurfaceWrites.h).
                     ('    if(method>=NativeAdrenoHandoffBase && method<=NativeAdrenoHandoffLast)\n',
                      '    if(method==BaldurMethodSurfaceWrites)return surfacesWritten(input,input_size,output_size);\n'
                      # When its jobs began and ended on the GPU (JobTimes.h).
                      '    if(method==BaldurMethodJobTimes)return baldur_job_times_ask(proc_selfpid(),input,input_size,output,output_size);\n'
                      '    if(method>=NativeAdrenoHandoffBase && method<=NativeAdrenoHandoffLast)\n'),
                     ('        status=dispatchWithScanoutWait(connection->live_,connection->core_,method,',
                      '        if(is_submit)orderTakeTurn(connection->live_,proc_selfpid(),connection->kernel_ || isRenderServer(connection->name_,sizeof connection->name_),lockWait);\n'
                      '        status=dispatchWithScanoutWait(connection->live_,connection->core_,method,'),
                     ('void fencePass(bool periodic)\n', 'void orderWakeFirst();\nvoid fencePass(bool periodic)\n'),
                     ('(after.triggers-before.triggers)+(after.completed-before.completed);\n    IOLockUnlock(g.lock);\n',
                      '(after.triggers-before.triggers)+(after.completed-before.completed);\n    orderWakeFirst();\n    IOLockUnlock(g.lock);\n')):
        require(publish.count(old) == 1, f'NativeAdrenoPublish.cpp changed: {old!r}')
        publish = publish.replace(old, new)
    publish = baldur_adreno_memory.patch(publish, baldur_adreno_memory.PUBLISH_EDITS, 'NativeAdrenoPublish.cpp')
    # baldur-gpu-turn: the display lets the GPU turn its pictures. Needs that file's globals, so it is compiled as its end.
    publish += '\n#include "BaldurGpuTurn.inc"\n'
    # baldur-mirror: Apple's scaling chip for the window server, done by the GPU. Once the driver's service is there.
    old = '    service->registerService();\n    return kIOReturnSuccess;\n'
    require(publish.count(old) == 1, f'NativeAdrenoPublish.cpp changed: {old!r}')
    publish = publish.replace(old, '    service->registerService();\n    baldur_mirror_start();\n    return kIOReturnSuccess;\n')
    publish = 'extern "C" void baldur_mirror_start(void);\n' + publish + '#include "BaldurMirror.inc"\n'
    patched = objs_dir / 'patched/NativeAdrenoPublish.cpp'
    patched.parent.mkdir(exist_ok=True)
    patched.write_text(publish)
    cpp_sources = [patched if src.name == patched.name else src for src in cpp_sources]

    for name, edits in (('NativeAdrenoSubmit.cpp', baldur_adreno_submit), ('NativeAdrenoMemory.cpp', baldur_adreno_memory)):
        patched = objs_dir / 'patched' / name
        patched.write_text(edits.patch((adreno_dir / name).read_text()))
        cpp_sources = [patched if src.name == name else src for src in cpp_sources]
    for src in cpp_sources:
        dst = objs_dir / (src.stem + '.o')
        extra = ('-include', str(a840_dir / 'NativeAdrenoGpuContext.h')) if src.name == 'NativeAdrenoPublish.cpp' else ()
        compile_cpp(src, dst, extra)
        objects.append(dst)
    objects += surface_calls(rec['arguments'], macos, objs_dir, [objs_dir / 'NativeAdrenoPublish.o'], '_baldur_gpu')

    # 4. Build staged AGXAccelerator against the IOAccelerator ABI of this macOS build's IOGraphicsFamily
    plan_path = tree / f"scripts/data/ioaccelerator-base-abi-{macos['build']}.json"
    require(plan_path.is_file(), f'Missing IOAccelerator ABI plan: {plan_path}')
    plan = json.loads(plan_path.read_text())
    require(plan['kernelcache_sha256'] == macos['kernelcache_sha256'], f'{plan_path.name} belongs to another kernel file')
    require(not plan['operational_overrides'] and plan['instance_bytes'] == 136 and plan['virtual_entries'] == 272,
            'Unexpected macOS 27.3 IOAccelerator base ABI')
    accelerator = (adreno_dir / 'NativeAdrenoAccelerator.cpp').read_text()
    for old, new in (('class AGXAccelerator : public NATIVE_ACCELERATOR_BASE {\n', tells + 'class AGXAccelerator : public NATIVE_ACCELERATOR_BASE {\n'),
                     ('    OSObject *copyProperty(const char *key) const APPLE_KEXT_OVERRIDE;\n};\n',
                      '    OSObject *copyProperty(const char *key) const APPLE_KEXT_OVERRIDE;\n    bool serializeProperties(OSSerialize *s) const APPLE_KEXT_OVERRIDE;\n};\n'),
                     ('OSObject *AGXAccelerator::copyProperty(const char *key) const\n{\n',
                      'bool AGXAccelerator::serializeProperties(OSSerialize *s) const\n{\n'
                      '    baldur_gpu_use_tell(const_cast<AGXAccelerator *>(this));\n    return IOService::serializeProperties(s);\n}\n'
                      'OSObject *AGXAccelerator::copyProperty(const char *key) const\n{\n'
                      '    if(key && !strcmp(key,"PerformanceStatistics"))baldur_gpu_use_tell(const_cast<AGXAccelerator *>(this));\n')):
        require(accelerator.count(old) == 1, f'NativeAdrenoAccelerator.cpp changed: {old!r}')
        accelerator = accelerator.replace(old, new)
    acc_src = objs_dir / 'patched/NativeAdrenoAccelerator.cpp'
    acc_src.write_text(accelerator)
    acc_obj = objs_dir / 'NativeAdrenoAccelerator.o'
    acc_late = objs_dir / 'NativeAdrenoAccelerator.late.o'
    compile_cpp(acc_src, acc_obj)
    raw = acc_obj.read_bytes()
    syms = object_symbols(raw)
    mangled = '13IOAccelerator'
    bindings = {
        f'__ZN{mangled}C2EPK11OSMetaClass': int(plan['protected_compatible_constructor_aliases'][0], 16),
        f'__ZN{mangled}D2Ev': int(plan['nondeleting_destructor'], 16),
        f'__ZN{mangled}10gMetaClassE': int(plan['metaclass'], 16),
    }
    undefined = {n for n, _, k in syms if k == 1 and mangled in n}
    extra = undefined - set(bindings)
    require(not extra and (undefined & set(bindings)), f'Unexpected IOAccelerator imports: {sorted(extra)}')
    slide = int(plan['collection_slide'], 16)
    text, addrs = '.text\n.p2align 2\n', ''
    for name, addr in sorted(bindings.items()):
        if name not in undefined:
            continue
        if name.endswith('gMetaClassE'):
            addrs += f'.globl {name}\n.set {name}, {addr + slide:#x}\n'
        else:
            addrs += f'.globl {name}.original\n.set {name}.original, {addr + slide:#x}\n'
            text += f'.globl {name}\n{name}:\n bti c\n b {name}.original\n'
    (objs_dir / 'acc-bindings.S').write_text(text)
    (objs_dir / 'acc-addresses.S').write_text(addrs)
    assemble(objs_dir / 'acc-bindings.S', objs_dir / 'acc-bindings.o')
    assemble(objs_dir / 'acc-addresses.S', objs_dir / 'acc-addresses.o')
    make_late(objcopy, acc_obj, acc_late, 'NativeAdrenoAccelerator.cpp')
    objects += [acc_late, objs_dir / 'acc-bindings.o', objs_dir / 'acc-addresses.o']

    # 5. Archive into build/adreno740/libAdreno740.a
    archive = out / 'libAdreno740.a'
    archive.unlink(missing_ok=True)
    run(['xcrun', 'ar', 'rcs', str(archive), *map(str, objects)])
    print(f'SUCCESS Adreno840 (TB323FU pure UniXNU): {len(objects)} objects -> {archive} ({archive.stat().st_size} B)')


if __name__ == '__main__':
    main()
