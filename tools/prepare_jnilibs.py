#!/usr/bin/env python3
"""Copy prebuilt rootfs binaries into android/app/src/main/jniLibs and normalise names.

Android only extracts APK native libraries whose file name ends with ".so"
(lib*.so), but Termux shared objects carry versioned sonames (libz.so.1,
libssl.so.4, libbusybox.so.1.38.0 ...). We rename them to names ending in ".so"
and rewrite the old soname string in every ELF's .dynstr in place, which updates
DT_NEEDED, DT_SONAME and the DT_VERNEED vn_file entries at once (new names are
kept at most as long as the old ones, so no offsets change).

Executables are expected to already be named lib<name>.so (libnginx.so,
libphp-fpm.so, libmariadbd.so, libbusybox.so ...) with DT_RUNPATH=$ORIGIN.

Usage:
    python3 tools/prepare_jnilibs.py \\
        --src /root/workspace/rootfs-prep/jnilibs-staging/lib/arm64-v8a \\
        --dest android/app/src/main/jniLibs/arm64-v8a
"""
from __future__ import annotations

import argparse
import re
import shutil
import struct
import subprocess
import sys
from pathlib import Path

SYSTEM_LIBS = {
    "libc.so", "libm.so", "libdl.so", "liblog.so", "libandroid.so", "libstdc++.so",
    "libz.so", "libEGL.so", "libGLESv2.so", "libGLESv1_CM.so", "libvulkan.so",
}


def normalized_name(name: str) -> str:
    """Returns a name ending in '.so' that is not longer than the original."""
    if re.fullmatch(r"lib.*\.so", name):
        return name
    match = re.match(r"lib(.+)\.so\.(.+)$", name)
    if not match:
        raise SystemExit(f"无法规范化的文件名（必须以 lib 开头且含 .so）: {name}")
    base, version = match.group(1), match.group(2)
    parts = version.split(".")
    while parts:
        candidate = f"lib{base}_{'_'.join(parts)}.so"
        if len(candidate) <= len(name):
            return candidate
        parts.pop()
    raise SystemExit(f"无法为 {name} 生成不更长的规范化名称")


def section_table(data: bytes) -> dict[str, tuple[int, int]]:
    """Minimal ELF64 section table: section name -> (file offset, size)."""
    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        raise ValueError("not a little-endian ELF64")
    e_shoff, = struct.unpack_from("<Q", data, 0x28)
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 0x3A)
    sections = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        name_off, _type, _flags, _addr, sh_offset, sh_size = struct.unpack_from("<IIQQQQ", data, off)
        sections.append((name_off, sh_offset, sh_size))
    _, strtab_off, strtab_size = sections[e_shstrndx]
    strtab = data[strtab_off:strtab_off + strtab_size]
    result = {}
    for name_off, sh_offset, sh_size in sections:
        end = strtab.find(b"\x00", name_off)
        name = strtab[name_off:end].decode("utf-8", "replace")
        result[name] = (sh_offset, sh_size)
    return result


def patch_dynstr(path: Path, renames: dict[str, str]) -> list[str]:
    """Overwrites old soname strings inside .dynstr; returns the names that were found."""
    data = bytearray(path.read_bytes())
    sections = section_table(bytes(data))
    dynstr_off, dynstr_size = sections[".dynstr"]
    changed = []
    for old, new in renames.items():
        needle = old.encode() + b"\x00"
        replacement = new.encode().ljust(len(needle) - 1, b"\x00") + b"\x00"
        start = dynstr_off
        end = dynstr_off + dynstr_size
        while True:
            idx = data.find(needle, start, end)
            if idx < 0:
                break
            data[idx:idx + len(needle)] = replacement
            changed.append(old)
            start = idx + len(needle)
    path.write_bytes(bytes(data))
    return changed


def needed_libs(elf: Path) -> list[str]:
    result = subprocess.run(["patchelf", "--print-needed", str(elf)], capture_output=True, text=True)
    if result.returncode != 0:
        raise SystemExit(f"patchelf --print-needed {elf} 失败: {result.stderr.strip()}")
    return [line.strip() for line in result.stdout.splitlines() if line.strip()]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", required=True, type=Path)
    parser.add_argument("--dest", required=True, type=Path)
    args = parser.parse_args()

    src: Path = args.src.resolve()
    dest: Path = args.dest.resolve()
    if not src.is_dir():
        raise SystemExit(f"源目录不存在: {src}")

    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)

    renames: dict[str, str] = {}
    for item in sorted(src.iterdir()):
        if not item.is_file() or item.is_symlink():
            continue
        new_name = normalized_name(item.name)
        if new_name != item.name:
            renames[item.name] = new_name
        shutil.copy2(item, dest / new_name)
        (dest / new_name).chmod(0o755)

    if len(set(renames.values())) != len(renames):
        raise SystemExit("重命名冲突")

    patched_files = 0
    for elf in sorted(dest.iterdir()):
        changed = patch_dynstr(elf, renames)
        if changed:
            patched_files += 1
        # Ensure DT_RUNPATH is $ORIGIN so dependencies resolve next to the binary.
        result = subprocess.run(["patchelf", "--print-rpath", str(elf)], capture_output=True, text=True)
        if result.stdout.strip() != "$ORIGIN":
            subprocess.run(["patchelf", "--set-rpath", "$ORIGIN", str(elf)], check=True)

    # Verify the dependency closure and that no stale soname remains in DT_NEEDED.
    present = {p.name for p in dest.iterdir()}
    missing: list[str] = []
    stale: list[str] = []
    for elf in sorted(dest.iterdir()):
        for lib in needed_libs(elf):
            if lib in renames:
                stale.append(f"{elf.name} still needs {lib}")
            if lib in SYSTEM_LIBS or lib in present:
                continue
            missing.append(f"{elf.name} -> {lib}")

    print(f"copied {len(present)} files to {dest}")
    if renames:
        print("renamed versioned libraries (soname strings rewritten in .dynstr):")
        for old, new in sorted(renames.items()):
            print(f"  {old} -> {new}")
    print(f"patched .dynstr in {patched_files} elfs")
    if stale:
        print("STALE DT_NEEDED entries:", file=sys.stderr)
        for item in stale:
            print("  " + item, file=sys.stderr)
    if missing:
        print("MISSING dependencies:", file=sys.stderr)
        for item in missing:
            print("  " + item, file=sys.stderr)
    if stale or missing:
        return 1
    print("dependency closure OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
