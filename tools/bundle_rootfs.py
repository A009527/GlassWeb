#!/usr/bin/env python3
"""Copy a data-only rootfs dist directory into android/app/src/main/assets/rootfs.

Archives are stored as "<filename>.bin" because AAPT2 transparently gunzips
assets whose name ends in ".gz" (renaming them and changing their bytes, which
would break the sha256 check). The app looks for both "<filename>" and
"<filename>.bin" when installing from APK assets.

Usage:
    python3 tools/bundle_rootfs.py --src dist/rootfs-data
"""
from __future__ import annotations

import argparse
import json
import shutil
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", required=True, type=Path, help="directory with manifest.json and component archives")
    parser.add_argument("--assets", type=Path, default=Path("android/app/src/main/assets/rootfs"))
    args = parser.parse_args()

    src: Path = args.src.resolve()
    manifest = json.loads((src / "manifest.json").read_text(encoding="utf-8"))
    dest = args.assets
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    shutil.copy2(src / "manifest.json", dest / "manifest.json")
    for component in manifest["components"]:
        filename = component["filename"]
        archive = src / filename
        if not archive.is_file():
            raise SystemExit(f"组件文件缺失: {archive}")
        target_name = filename if filename.endswith(".bin") else f"{filename}.bin"
        shutil.copy2(archive, dest / target_name)
        print(f"  {filename} -> {target_name} ({archive.stat().st_size} bytes)")
    print(f"bundled rootfs {manifest['version']} into {dest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
