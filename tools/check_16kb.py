#!/usr/bin/env python3
"""Static 16 KB page-size compatibility check for a directory of ELF64 files.

For every PT_LOAD segment in every file: p_align must be >= 0x4000 (16384) and
p_offset % p_align == p_vaddr % p_align (ELF congruence). Android 15+ 16 KB-page
devices require native libraries/executables to meet this.

Note: this host is aarch64; the NDK's llvm-readelf is a linux-x86_64 binary and
cannot be executed here, so PT_LOAD headers are parsed directly (ELF64 LE).

Usage: python3 scripts/check_16kb.py <dir> [<dir> ...]
"""
from __future__ import annotations

import struct
import sys
from pathlib import Path

MIN_ALIGN = 0x4000


def check(path: Path) -> tuple[bool, int, list[str]]:
    data = path.read_bytes()
    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        return False, 0, ["not little-endian ELF64"]
    e_phoff, = struct.unpack_from("<Q", data, 0x20)
    e_phentsize, = struct.unpack_from("<H", data, 0x36)
    e_phnum, = struct.unpack_from("<H", data, 0x38)
    aligns: list[int] = []
    problems: list[str] = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type, = struct.unpack_from("<I", data, off)
        if p_type != 1:  # PT_LOAD
            continue
        p_offset, p_vaddr, _paddr, _filesz, _memsz, p_align = struct.unpack_from(
            "<QQQQQQ", data, off + 8
        )
        aligns.append(p_align)
        if p_align < MIN_ALIGN:
            problems.append(f"PT_LOAD p_align={p_align:#x} (< 0x4000)")
        elif p_align and (p_offset % p_align) != (p_vaddr % p_align):
            problems.append(f"PT_LOAD not congruent (off={p_offset:#x}, vaddr={p_vaddr:#x}, align={p_align:#x})")
    if not aligns:
        problems.append("no PT_LOAD segment")
    return not problems, min(aligns) if aligns else 0, problems


def main() -> int:
    roots = [Path(a) for a in sys.argv[1:]] or [Path(__file__).resolve().parent.parent.parent / "glassweb/android/app/src/main/jniLibs/arm64-v8a"]
    total = 0
    bad = 0
    for root in roots:
        for p in sorted(root.iterdir()):
            if not p.is_file() or p.name.startswith("."):
                continue
            total += 1
            ok, min_align, problems = check(p)
            if not ok:
                bad += 1
                print(f"FAIL {p.name}: " + "; ".join(problems))
    print(f"checked {total} ELF files, failures: {bad}, requirement: PT_LOAD p_align >= 0x4000 and congruent")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
