#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Shared helpers for Baldur (TB323FU / SM8850P) XNU static driver archive build scripts."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import struct
import subprocess
import tomllib
from pathlib import Path


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_helper(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(module)
    return module


def macos_build() -> dict:
    """The macOS that is being built: its profile's name, its build number and the sum of its kernel file, from the profile the build tool names. Only in
    the kernel step: what is packed with the system (helper programs) belongs to no build."""
    path = Path(os.environ["UNIXNU_OS_PROFILE"])
    profile = tomllib.loads(path.read_text())
    return {"profile": profile["os"]["name"], "build": profile["ipsw"]["build"],
            "kernelcache_sha256": profile["kernel"]["prelink"]["kernelcache_sha256"]}


def resolve_context() -> tuple[Path, Path, Path]:
    device = Path(os.environ["UNIXNU_DEVICE"]).resolve()
    tree = Path.cwd().resolve()
    catalog = tree / "components.toml"
    if not catalog.is_symlink():
        raise SystemExit("Expected framework components.toml symlink in resolved UniXNU tree")
    framework = catalog.resolve().parent
    return device, tree, framework


def load_compile_record(tree: Path, rel: str) -> dict:
    records = tree / "build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837"
    path = records / rel
    if not path.is_file():
        raise SystemExit(f"Missing XNU compile record: {path}")
    return json.loads(path.read_text().strip().rstrip(","))


def build_compile_cmd(
    record: dict,
    source: Path,
    output: Path,
    include_dirs: list[Path],
    extra_flags: list[str],
    *,
    c_only: bool = False,
) -> list[str]:
    args = record["arguments"]
    cmd: list[str] = []
    i = 0
    replaced = False
    while i < len(args):
        val = args[i]
        if val == record["file"]:
            cmd.append(str(source))
            replaced = True
        elif val == "-o":
            cmd.extend(["-o", str(output)])
            i += 1
        elif val in ("-MF", "-MT", "-MQ", "-MJ"):
            i += 1
        elif val in ("-MD", "-MMD", "-MP"):
            pass
        elif val == "-Xclang" and i + 1 < len(args) and args[i + 1].startswith("-W"):
            i += 1
        elif val.startswith("--target="):
            cmd.append("--target=arm64e-apple-ios27.0")
        elif not val.startswith("-W"):
            cmd.append(val)
        i += 1
    if not replaced:
        raise SystemExit("XNU compile record did not contain its source file argument")
    base_warn = ["-Wall", "-Wextra", "-Wno-unused-parameter", "-mgeneral-regs-only"]
    if not c_only:
        base_warn += [
            "-Wno-c99-designator",
            "-Wno-reorder-init-list",
            "-Wno-deprecated-enum-enum-conversion",
            "-Wno-unnecessary-virtual-specifier",
        ]
    cmd += extra_flags + base_warn
    for inc in include_dirs:
        cmd += ["-I", str(inc)]
    cmd += ["-MD", "-MF", str(output.with_suffix(".d"))]
    return cmd


def defer_constructor(obj: Path, late: Path, init_symbol: str) -> None:
    """Rename __mod_init_func -> __mod_deferred and expose init_symbol externally."""
    data = bytearray(obj.read_bytes())
    if struct.unpack_from("<I", data)[0] != 0xFEEDFACF:
        raise SystemExit(f"{obj}: not a 64-bit Mach-O object")
    count = struct.unpack_from("<I", data, 16)[0]
    symtab, renamed, offset = None, 0, 32
    for _ in range(count):
        command, size = struct.unpack_from("<II", data, offset)
        if command == 0x19:
            nsects = struct.unpack_from("<I", data, offset + 64)[0]
            for idx in range(nsects):
                sect = offset + 72 + idx * 80
                if data[sect : sect + 16].rstrip(b"\0") == b"__mod_init_func":
                    data[sect : sect + 16] = b"__mod_deferred\0\0"
                    flags = struct.unpack_from("<I", data, sect + 64)[0]
                    struct.pack_into("<I", data, sect + 64, flags & ~0xFF)
                    renamed += 1
        elif command == 0x2:
            symtab = struct.unpack_from("<IIII", data, offset + 8)
        offset += size
    if not renamed:
        raise SystemExit(f"{obj}: missing __mod_init_func section")
    if symtab is None:
        raise SystemExit(f"{obj}: missing LC_SYMTAB")
    symoff, nsyms, stroff, _ = symtab
    exposed = 0
    target_bytes = init_symbol.encode()
    for idx in range(nsyms):
        entry = symoff + idx * 16
        strx, n_type = struct.unpack_from("<IB", data, entry)
        name = bytes(data[stroff + strx :]).split(b"\0", 1)[0]
        if name == target_bytes:
            struct.pack_into("<B", data, entry + 4, n_type | 0x01)
            exposed += 1
    if not exposed:
        raise SystemExit(f"{obj}: deferred constructor symbol {init_symbol} not found")
    late.write_bytes(bytes(data))


def scan_external_strong_symbols(tree: Path, self_dir: Path) -> set[str]:
    """Collect strong external symbols already defined by sibling archives."""
    archives = [
        p for p in sorted((tree / "build").glob("*/*.a"))
        if p.parent.resolve() != self_dir.resolve()
    ]
    if not archives:
        return set()
    out = subprocess.check_output(["xcrun", "nm", "-m", *[str(a) for a in archives]], text=True)
    strong: set[str] = set()
    for line in out.splitlines():
        # Hidden weak stubs print as "weak private external": they are not strong definitions either.
        if " weak external " in line or " weak private external " in line or "(undefined)" in line:
            continue
        if " external " in line:
            sym = line.rsplit(" ", 1)[-1].strip()
            if sym:
                strong.add(sym)
    return strong


def layout_path(name: str, macos: dict) -> Path:
    """Where the layout NAME (legacy-display, net-ether, iosurface) of the macOS build that is being built lies. tools/move-layout.py makes one for another build."""
    return Path(__file__).parent / f"{name}-{macos['build']}.json"


def layout(name: str, macos: dict) -> dict:
    path = layout_path(name, macos)
    if not path.is_file():
        raise SystemExit(f"{path.name} is missing: tools/move-layout.py makes it from another build's")
    table = json.loads(path.read_text())
    if table["kernelcache_sha256"] != macos["kernelcache_sha256"]:
        raise SystemExit(f"{path.name} belongs to another kernel file")
    return table


def surface_calls(arguments: list, macos: dict, output: Path, objects: list, prefix: str = "") -> list[Path]:
    """The kernel link does not see Apple's IOSurface extension. Its functions stand at fixed places (the prelinked extensions keep theirs, moved by one
    distance), so each one the objects call gets a two-instruction jump. Two archives cannot both define the same symbol: the second gives its calls a
    prefix (GPU_SURFACE in BaldurSurfaceWrites.inc) and gets jumps under that name."""
    table = layout("iosurface", macos)
    functions, slide = table["functions"], int(table["collection_slide"], 16)
    wanted = set()
    for obj in objects:
        lines = subprocess.run(["xcrun", "nm", "-u", "-j", str(obj)], check=True, capture_output=True, text=True).stdout.split()
        wanted |= {name for name in lines if "IOSurface" in name and name.startswith(prefix)}
    missing = sorted(name for name in wanted if name[len(prefix):] not in functions)
    if missing:
        raise SystemExit(f"no address for {missing}")
    text, places = ".text\n.p2align 2\n", ""
    for name in sorted(wanted):
        places += f".globl {name}.original\n.set {name}.original, {int(functions[name[len(prefix):]], 16) + slide:#x}\n"
        text += f".globl {name}\n{name}:\n bti c\n b {name}.original\n"
    assemble = arguments[:1]
    for at, word in enumerate(arguments[:-1]):
        if word in ("-target", "-isysroot", "-arch"):
            assemble += [word, arguments[at + 1]]
        elif word.startswith("--target=") or "version-min=" in word:
            assemble.append(word)
    made = []
    for stem, body in (("surface-calls", text), ("surface-places", places)):
        (output / f"{stem}.S").write_text(body)
        made.append(output / f"{stem}.o")
        subprocess.run([*assemble, "-c", str(output / f"{stem}.S"), "-o", str(made[-1])], check=True)
    return made


def coalesce_weak_for_fixup_chains(
    tree: Path,
    self_dir: Path,
    objects: list[Path],
    label: str = "baldur",
) -> None:
    """Clear N_WEAK_DEF on one copy of each unoverridden weak default so arm64e
    ld64 -fixup_chains binds it statically (0 chained fixup imports) without mutating LC_DYSYMTAB."""
    N_STAB, N_PEXT, N_TYPE, N_EXT, N_SECT, N_WEAK_DEF = 0xE0, 0x10, 0x0E, 0x01, 0x0E, 0x0080

    external_strong = scan_external_strong_symbols(tree, self_dir)
    datas = [bytearray(p.read_bytes()) for p in objects]
    defs: dict[str, list[tuple[int, int, int, bool, bool]]] = {}

    for idx, data in enumerate(datas):
        magic, _, _, kind, ncmds = struct.unpack_from("<5I", data, 0)
        if magic != 0xFEEDFACF or kind != 1:
            continue
        off = 32
        symtab = None
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", data, off)
            if cmd == 2:
                symtab = struct.unpack_from("<4I", data, off + 8)
                break
            off += size
        if not symtab:
            continue
        symoff, nsyms, stroff, strsize = symtab
        strings = bytes(data[stroff : stroff + strsize])
        for s in range(nsyms):
            at = symoff + 16 * s
            strx, n_type, _, n_desc, _ = struct.unpack_from("<IBBHQ", data, at)
            if (n_type & N_STAB) or not (n_type & N_EXT) or (n_type & N_TYPE) != N_SECT:
                continue
            name = strings[strx : strings.index(b"\0", strx)].decode("utf-8", errors="ignore")
            defs.setdefault(name, []).append((idx, at, n_desc, bool(n_desc & N_WEAK_DEF), bool(n_type & N_PEXT)))

    modified: set[int] = set()
    strengthened: list[str] = []
    deferred_external: list[str] = []

    for name, entries in sorted(defs.items()):
        if name.startswith("__Z"):
            continue
        strong = [e for e in entries if not e[3]]
        if len(strong) > 1:
            names = ", ".join(objects[e[0]].name for e in strong)
            raise SystemExit(f"{label}: duplicate strong symbol {name} in {names}")
        if strong:
            continue
        if name in external_strong:
            deferred_external.append(name)
            continue
        k_idx, k_at, k_desc, k_weak, k_pext = entries[0]
        if k_weak and not k_pext:
            struct.pack_into("<H", datas[k_idx], k_at + 6, k_desc & ~N_WEAK_DEF)
            modified.add(k_idx)
            strengthened.append(name)

    for idx in modified:
        objects[idx].write_bytes(bytes(datas[idx]))
    print(
        f"{label}: strengthened {len(strengthened)} weak defaults; "
        f"left {len(deferred_external)} to sibling archives ({', '.join(deferred_external[:8])})"
    )


def pack_archive_and_invalidate(
    tree: Path,
    archive: Path,
    objects: list[Path],
    stamp_name: str,
) -> None:
    archive.parent.mkdir(parents=True, exist_ok=True)
    archive.unlink(missing_ok=True)
    subprocess.run(["xcrun", "ar", "rcs", str(archive), *[str(o) for o in objects]], check=True)
    digest = sha256_file(archive)
    stamp = archive.parent / f".baldur-{stamp_name}-link-input.json"
    prev = json.loads(stamp.read_text()).get("archive_sha256") if stamp.is_file() else None
    if prev != digest:
        kernel_dir = tree / "build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837"
        for target in (
            kernel_dir / "mach.development.bcm2837",
            kernel_dir / "mach.development.bcm2837.unstripped",
            kernel_dir / "mach.development.bcm2837.unstripped.noctf",
        ):
            target.unlink(missing_ok=True)
    stamp.write_text(json.dumps({"archive": str(archive), "archive_sha256": digest}, indent=2) + "\n")
    print(f"archive: {archive.name} sha256={digest[:16]}...")
