#!/usr/bin/env python3
"""Build TurnipMetal (a Metal driver on Mesa's Turnip) for this tablet's Adreno 840 on a Mac, for macOS.

  build.py setup      fetch the pinned Mesa and LLVM, and Meson into a virtual environment
  build.py all        everything below in order
  build.py host       the shader compiler for this Mac, and the driver's built-in shaders
  build.py turnip     Mesa's compiler for the plug-in
  build.py backend    Mesa's Turnip and the back end
  build.py llvm       LLVM's bitcode reader
  build.py compiler   libAdrenoCompiler.dylib
  build.py driver     out/TurnipMetal.bundle
  build.py lab        out/lab: the shader compiler as a program of this Mac, over .metallib files

Upstream builds in a Linux container for Intel (docs/BUILDING.en.md there); AetherMetal showed that a Mac can do it. The sources are the clone
in src/yzddmr6__TurnipMetal at PIN below with patches/*.patch on top, in a copy: the clone is never changed.

Environment: JOBS (6), LLVM (/opt/homebrew/opt/llvm), TURNIP_WORK (src/turnip-work)."""
import hashlib
import os
import shlex
import shutil
import subprocess
import sys
import tarfile
import tomllib
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOP = HERE.parents[1]
CLONE = TOP / 'src/yzddmr6__TurnipMetal'
PIN = '59a4371f'                                       # what the OnePlus port's 1.3.0 has
WORK = Path(os.environ.get('TURNIP_WORK', TOP / 'src/turnip-work'))
SOURCE, CACHE, OUT = WORK / 'source', WORK / 'cache', WORK / 'out'
LLVM = Path(os.environ.get('LLVM', '/opt/homebrew/opt/llvm')) / 'bin'
LD = '/usr/bin/ld'
JOBS = os.environ.get('JOBS', '6')
MACOS = '26.0'
PYTHON = ('meson==1.12.1', 'ninja==1.13.2', 'mako==1.4.3', 'pyyaml==6.0.3', 'packaging', 'markupsafe')
RELEASE = ['buildtype=release', 'b_ndebug=true']
NO_KERNEL = 'freedreno-kmds=wsl'
GLSLANG = 'https://github.com/KhronosGroup/glslang', '16.2.0', 'f0bd0257c308b9a26562c1a30c4748a0219cc951'    # Mesa asks for --no-link, which Homebrew's 13.0.0 does not know
sys.dont_write_bytecode = True


def run(*args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, **kwargs)


def ask(*args, **kwargs):
    return run(*args, capture_output=True, text=True, **kwargs).stdout.strip()


SDK = Path(ask('xcrun', '--sdk', 'macosx', '--show-sdk-path'))
SDK_VERSION = ask('xcrun', '--sdk', 'macosx', '--show-sdk-version')
TARGET = ['-target', f'arm64e-apple-macos{MACOS}', '-isysroot', str(SDK), '-fstack-protector-strong']


def source():
    """The clone at PIN with our patches. Written anew only when one of them changed; files that stay the same keep their time."""
    patches = sorted((HERE / 'patches').glob('*.patch'))
    stamp, wanted = WORK / 'source.stamp', PIN + ''.join(p.read_text() for p in patches)
    if stamp.is_file() and stamp.read_text() == wanted:
        return
    fresh = WORK / 'fresh'
    shutil.rmtree(fresh, ignore_errors=True)
    fresh.mkdir(parents=True)
    with subprocess.Popen(['git', '-C', str(CLONE), 'archive', PIN], stdout=subprocess.PIPE) as archive:
        run('tar', '-x', '-C', fresh, stdin=archive.stdout)
    if archive.returncode:
        raise SystemExit(f'{CLONE} has no {PIN}')
    for patch in patches:
        run('patch', '--batch', '--forward', '--fuzz=0', '-s', '-p1', '-d', fresh, '-i', patch)
    names = {p.relative_to(fresh) for p in fresh.rglob('*') if p.is_file()}
    SOURCE.mkdir(exist_ok=True)
    for stale in {p.relative_to(SOURCE) for p in SOURCE.rglob('*') if p.is_file()} - names:
        (SOURCE / stale).unlink()
    for name in names:
        old, new = SOURCE / name, fresh / name
        if not old.is_file() or old.read_bytes() != new.read_bytes():
            old.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(new, old)
    shutil.rmtree(fresh)
    stamp.write_text(wanted)


def modules():
    """Upstream's own build helpers, told where this Mac has its tools."""
    global mb, mc, md
    sys.path.insert(0, str(SOURCE / 'tools'))
    import metal_backend as mb
    import metal_compiler as mc
    import metal_driver as md
    mb.LLVM = mc.LLVM = md.LLVM = LLVM
    mb.LINKER = LD


def setup():
    CACHE.mkdir(parents=True, exist_ok=True)
    venv = CACHE / 'venv'
    if not (venv / 'bin/meson').is_file():
        run(sys.executable, '-m', 'venv', venv)
        run(venv / 'bin/pip', 'install', '--quiet', *PYTHON)
    mb.fetch(CACHE / 'mesa.git')
    pin = tomllib.loads((SOURCE / 'pins/metal-compiler.lock.toml').read_text())['llvm']
    for name, digest in pin['sha256'].items():
        if (CACHE / 'llvm-src' / name).is_dir():
            continue
        archive = CACHE / f'{name}-{pin["version"]}.tar.xz'
        if not archive.is_file():
            print('fetching', archive.name, flush=True)
            urllib.request.urlretrieve(pin['url'].format(name=name), archive)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            raise SystemExit(f'{archive} is not the file the pin names')
        with tarfile.open(archive) as files:
            files.extractall(CACHE / 'llvm-src', filter='data')
        (CACHE / 'llvm-src' / f'{name}-{pin["version"]}.src').rename(CACHE / 'llvm-src' / name)
        archive.unlink()
    os.environ['PATH'] = f'/opt/homebrew/bin:{os.environ["PATH"]}'
    glslang()


def glslang():
    """The compiler of Mesa's own shaders, in the work folder: nothing on this Mac is changed for it."""
    program = CACHE / 'glslang/bin/glslangValidator'
    if program.is_file():
        return
    url, tag, commit = GLSLANG
    source, build = CACHE / 'glslang-src', CACHE / 'glslang-build'
    shutil.rmtree(source, ignore_errors=True)
    run('git', 'clone', '--quiet', '--depth', '1', '--branch', tag, url, source, stderr=subprocess.DEVNULL)
    if ask('git', '-C', source, 'rev-parse', 'HEAD') != commit:
        raise SystemExit(f'glslang {tag} is not {commit}')
    run('cmake', '-G', 'Ninja', '-S', source, '-B', build, '-DCMAKE_BUILD_TYPE=Release', '-DENABLE_OPT=OFF', '-DGLSLANG_TESTS=OFF',
        f'-DCMAKE_MAKE_PROGRAM={CACHE / "venv/bin/ninja"}', f'-DCMAKE_INSTALL_PREFIX={CACHE / "glslang"}', stdout=subprocess.DEVNULL)
    run('cmake', '--build', build, '--target', 'install', '-j', JOBS, stdout=subprocess.DEVNULL)


def environment():
    venv = CACHE / 'venv/bin'
    if not (venv / 'meson').is_file():
        raise SystemExit('run build.py setup first')
    os.environ.update(PATH=f'{venv}:{CACHE / "glslang/bin"}:/opt/homebrew/opt/bison/bin:/opt/homebrew/bin:{os.environ["PATH"]}', LC_ALL='C', PYTHONDONTWRITEBYTECODE='1',
                      TOOLCHAIN='homebrew-llvm', NINJA_STATUS='[%f/%t] ', MACOS_SDK=str(SDK))
    for name in ('CFLAGS', 'CXXFLAGS', 'CPPFLAGS', 'LDFLAGS'):
        os.environ.pop(name, None)
    # By name, or Meson puts Homebrew's ccache before them, which may be broken (2 January 2027: built for an older libfmt).
    for name in ('CC', 'CC_FOR_BUILD', 'OBJC', 'OBJC_FOR_BUILD'):
        os.environ[name] = '/usr/bin/clang'
    for name in ('CXX', 'CXX_FOR_BUILD'):
        os.environ[name] = '/usr/bin/clang++'
    OUT.mkdir(exist_ok=True)


def cross():
    file = WORK / 'macos.cross'
    text = '[binaries]\n' + ''.join(f"{k} = ['{LLVM / t}']\n" for k, t in (('c', 'clang'), ('cpp', 'clang++'), ('objc', 'clang')))
    text += f"ar = '{LLVM / 'llvm-ar'}'\npkg-config = '/usr/bin/false'\n"
    text += "[host_machine]\nsystem = 'darwin'\ncpu_family = 'aarch64'\ncpu = 'arm64'\nendian = 'little'\n"
    text += '[properties]\nneeds_exe_wrapper = true\n[built-in options]\n'
    for key in ('c', 'cpp', 'objc'):
        text += f'{key}_args = {TARGET!r}\n{key}_link_args = {[*TARGET, "--ld-path=" + LD]!r}\n'
    if not file.is_file() or file.read_text() != text:
        file.write_text(text)
    return file


def host():
    build = mb.Build(WORK / 'mesa', WORK / 'build-host', [NO_KERNEL, 'buildtype=release', 'b_ndebug=false'], None, JOBS)
    build.prefix, build.nm, build.ar = '_', LLVM / 'llvm-nm', LLVM / 'llvm-ar'         # Apple's names have a leading underscore here too
    library = build.archive(WORK / 'host/libturnip.a', vulkan=False)
    (WORK / 'host/flags').write_text(build.flags())
    program, header = WORK / 'builtin-shaders', WORK / 'builtin_shaders.h'
    made = build.compile(build.tree / 'src/freedreno/vulkan/darwin/backend/builtin_shaders.cc', 'tu_shader.cc', WORK / 'builtin-shaders.o', '-std=c++20')
    run('c++', made, library, '-lz', '-o', program)
    text = ask(program) + '\n'
    if not header.is_file() or header.read_text() != text:
        header.write_text(text)


def turnip():
    build = mb.Build(WORK / 'mesa', WORK / 'build-compiler', [NO_KERNEL, *RELEASE], cross(), JOBS)
    build.archive(WORK / 'compiler/libturnip.a', vulkan=False)
    (WORK / 'compiler/flags').write_text(build.flags())


def backend():
    if not (WORK / 'builtin_shaders.h').is_file():
        host()                                         # the built-in shaders are compiled there and are part of the driver
    options = ['freedreno-kmds=darwin', f'turnip-builtin-shaders={WORK / "builtin_shaders.h"}', *RELEASE]
    mb.Build(WORK / 'mesa', WORK / 'build-driver', options, cross(), JOBS).archive(WORK / 'driver/libadreno.a', vulkan=True)


def generator(*targets):
    """LLVM of the pinned version for this Mac: the generator of its tables must be of its sources' own version."""
    build = WORK / 'llvm-host'
    if not (build / 'build.ninja').is_file():
        run('cmake', '-G', 'Ninja', '-S', CACHE / 'llvm-src/llvm', '-B', build, '-DCMAKE_BUILD_TYPE=MinSizeRel', '-DLLVM_TARGETS_TO_BUILD=',
            *(f'-DLLVM_{n}=OFF' for n in ('INCLUDE_TESTS', 'INCLUDE_BENCHMARKS', 'INCLUDE_EXAMPLES', 'ENABLE_ZSTD', 'ENABLE_ZLIB', 'ENABLE_LIBXML2')),
            stdout=subprocess.DEVNULL)
    run('ninja', '-C', build, '-j' + JOBS, *targets)
    return build


def llvm():
    # Two files of LLVM 21 use malloc() and setpriority() without their headers, which this SDK no longer brings along: stdlib.h has both.
    build, flags = WORK / 'llvm-build', shlex.join(TARGET)
    tables = generator('llvm-tblgen') / 'bin/llvm-tblgen'
    wanted = dict(
        CMAKE_SYSTEM_NAME='Darwin', CMAKE_SYSTEM_PROCESSOR='arm64', CMAKE_OSX_SYSROOT=SDK, CMAKE_BUILD_TYPE='MinSizeRel',
        CMAKE_C_COMPILER=LLVM / 'clang', CMAKE_CXX_COMPILER=LLVM / 'clang++', CMAKE_ASM_COMPILER=LLVM / 'clang', CMAKE_AR=LLVM / 'llvm-ar',
        CMAKE_RANLIB=LLVM / 'llvm-ranlib', CMAKE_C_FLAGS=flags, CMAKE_CXX_FLAGS=flags + ' -include stdlib.h',
        CMAKE_TRY_COMPILE_TARGET_TYPE='STATIC_LIBRARY',
        LLVM_NATIVE_TOOL_DIR=LLVM, LLVM_TABLEGEN=tables, LLVM_HOST_TRIPLE='arm64e-apple-darwin25', LLVM_TARGETS_TO_BUILD='',
        **{'LLVM_' + n: 'OFF' for n in (
            'BUILD_TOOLS', 'INCLUDE_TESTS', 'INCLUDE_UTILS', 'INCLUDE_EXAMPLES', 'INCLUDE_BENCHMARKS', 'INCLUDE_DOCS', 'ENABLE_ZLIB', 'ENABLE_ZSTD',
            'ENABLE_LIBXML2', 'ENABLE_LIBEDIT', 'ENABLE_LIBPFM', 'ENABLE_ASSERTIONS', 'ENABLE_CRASH_OVERRIDES', 'ENABLE_BACKTRACES')})
    stamp, text = build / 'options', '\n'.join(f'{k}={v}' for k, v in wanted.items())
    if not stamp.is_file() or stamp.read_text() != text:
        shutil.rmtree(build, ignore_errors=True)
        build.mkdir(parents=True)
        run('cmake', '-G', 'Ninja', '-S', CACHE / 'llvm-src/llvm', '-B', build, *(f'-D{k}={v}' for k, v in wanted.items()), stdout=subprocess.DEVNULL)
        stamp.write_text(text)
    run('ninja', '-C', build, '-j' + JOBS, *('LLVM' + n for n in mc.LLVM_LIBRARIES))


def units(sources, objects, flags):
    objects.mkdir(parents=True, exist_ok=True)

    def one(unit):
        target = objects / (unit.stem + '.o')
        return target, subprocess.run([str(a) for a in (LLVM / 'clang++', *flags, '-c', unit, '-o', target)]).returncode

    with ThreadPoolExecutor(int(JOBS)) as pool:
        made = list(pool.map(one, sources))
    if any(code for _, code in made):
        raise SystemExit('not everything compiled')
    return [target for target, _ in made]


def lines(file):
    return file.read_text().split('\n')[:-1]


def sign(path):
    run('/usr/bin/codesign', '-f', '-s', '-', path, stderr=subprocess.DEVNULL)


def compiler():
    includes = [f'-isystem{CACHE / "llvm-src/llvm/include"}', f'-isystem{WORK / "llvm-build/include"}']
    flags = [*TARGET, '-std=c++20', '-O2', '-fno-rtti', '-fvisibility=hidden', '-Wall', *lines(WORK / 'compiler/flags'), *includes]
    objects = units(sorted((SOURCE / 'compiler').glob('*.cpp')), WORK / 'objects-compiler', flags)
    product = OUT / 'libAdrenoCompiler.dylib'
    run(LD, '-dylib', '-arch', 'arm64e', '-platform_version', 'macos', MACOS, SDK_VERSION, '-syslibroot', SDK, '-dead_strip', '-S', '-x', '-install_name',
        '@rpath/libMetalCompiler.dylib', '-exported_symbol', '_MTLCompiler*', '-o', product, *objects, WORK / 'compiler/libturnip.a',
        *(WORK / f'llvm-build/lib/libLLVM{n}.a' for n in mc.LLVM_LIBRARIES), '-lc++', '-lz', '-lSystem')
    sign(product)
    print(product, product.stat().st_size)


def lab():
    libraries = generator(*('LLVM' + n for n in mc.LLVM_LIBRARIES)) / 'lib'
    includes = [f'-isystem{CACHE / "llvm-src/llvm/include"}', f'-isystem{libraries.parent / "include"}']
    flags = ['-std=c++20', '-O2', '-fno-rtti', *lines(WORK / 'host/flags'), *includes, '-I', SOURCE / 'compiler']
    sources = [f for f in sorted((SOURCE / 'compiler').glob('*.cpp')) if f.name != 'plugin.cpp']
    objects = units([*sources, HERE / 'lab.cpp'], WORK / 'objects-lab', flags)
    run(LLVM / 'clang++', '-o', OUT / 'lab', *objects, WORK / 'host/libturnip.a', *(libraries / f'libLLVM{n}.a' for n in mc.LLVM_LIBRARIES), '-lz')


def driver():
    flags = [*TARGET, '-std=c++20', '-O2', '-fobjc-arc', '-fno-exceptions', '-fvisibility=hidden', '-Wall', '-Wno-unguarded-availability-new',
             '-I', WORK / 'mesa/include']
    objects = units(sorted((SOURCE / 'driver').rglob('*.mm')), WORK / 'objects-driver', flags)
    frameworks = WORK / 'frameworks'                   # what the driver uses of a framework that has no SDK
    (frameworks / 'IOGPU.framework').mkdir(parents=True, exist_ok=True)
    (frameworks / 'IOGPU.framework/IOGPU.tbd').write_text(md.IOGPU_TBD)
    bundle = OUT / 'TurnipMetal.bundle'
    shutil.rmtree(bundle, ignore_errors=True)
    contents, resources = bundle / 'Contents', bundle / 'Contents/Resources'
    (contents / 'MacOS').mkdir(parents=True)
    resources.mkdir()
    names = ['Foundation', 'CoreFoundation', 'Metal', 'IOSurface', 'IOKit', 'IOGPU']
    run(LD, '-arch', 'arm64e', '-platform_version', 'macos', MACOS, SDK_VERSION, '-syslibroot', SDK, '-bundle', '-dead_strip',
        '-exported_symbol', md.PRINCIPAL, '-F', frameworks, '-S', '-o', contents / 'MacOS/TurnipMetal', *objects, WORK / 'driver/libadreno.a',
        *(a for n in names for a in ('-framework', n)), '-lobjc', '-lc++', '-lz', '-lSystem')
    shutil.copyfile(SOURCE / 'driver/Info.plist', contents / 'Info.plist')
    plugin = resources / 'libAdrenoCompiler.dylib'
    shutil.copyfile(OUT / 'libAdrenoCompiler.dylib', plugin)
    plugin.chmod(0o755)
    (resources / 'compiler.identity').write_bytes(md.compiler_identity(plugin))
    sign(bundle)
    print(bundle, sum(f.stat().st_size for f in bundle.rglob('*') if f.is_file()))


STEPS = {'host': host, 'turnip': turnip, 'backend': backend, 'llvm': llvm, 'compiler': compiler, 'driver': driver, 'lab': lab}


def main():
    wanted = sys.argv[1:]
    if not wanted or set(wanted) - {'setup', 'all', *STEPS}:
        raise SystemExit(__doc__)
    WORK.mkdir(parents=True, exist_ok=True)
    source()
    modules()
    if 'setup' in wanted:
        setup()
    steps = [s for w in wanted if w != 'setup' for s in (('host', 'turnip', 'backend', 'llvm', 'compiler', 'driver') if w == 'all' else (w,))]
    if not steps:
        return
    environment()
    mb.prepare(CACHE / 'mesa.git', WORK / 'mesa')
    for step in steps:
        print(f'== {step}', flush=True)
        STEPS[step]()


if __name__ == '__main__':
    main()
