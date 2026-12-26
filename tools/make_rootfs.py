#!/usr/bin/env python3
"""Package a rootfs for GlassWeb and generate its manifest.json.

Expected input layout (one directory per component, contents are archived at the
rootfs root — e.g. nginx/bin/nginx becomes rootfs/bin/nginx):

    staging/
      nginx/
        component.json        # optional: {"id": "nginx", "name": "Nginx", "version": "1.27.0"}
        bin/nginx
        ...
      php-fpm/
        component.json
        bin/php-fpm
        ...
      mariadb/
        component.json
        bin/mariadbd
        ...

Usage:
    python3 tools/make_rootfs.py \\
        --staging staging/ \\
        --version 1.0.0 \\
        --arch arm64-v8a \\
        --base-url https://mirror.example.com/glassweb/rootfs/1.0.0 \\
        --critical bin/nginx,bin/php-fpm,bin/mariadbd \\
        --out dist/1.0.0

The script writes one .tar.gz per component plus manifest.json into --out and
prints a summary. Upload the whole --out directory to the URL given in --base-url.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import os
import sys
import tarfile
from pathlib import Path

SUPPORTED_ARCHES = {"arm64-v8a", "armeabi-v7a", "x86_64", "x86"}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_tar_gz(component_dir: Path, archive_path: Path) -> None:
    """Creates a deterministic .tar.gz with contents at the archive root."""
    files: list[Path] = []
    for root, dirs, names in os.walk(component_dir):
        dirs.sort()
        names.sort()
        for name in names:
            path = Path(root) / name
            if path.name == "component.json" and path.parent == component_dir:
                continue
            if path.is_symlink():
                files.append(path)
            elif path.is_file():
                files.append(path)
    files.sort(key=lambda p: p.relative_to(component_dir).as_posix())

    with archive_path.open("wb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tar:
                for path in files:
                    rel = path.relative_to(component_dir).as_posix()
                    info = tar.gettarinfo(str(path), arcname=rel)
                    info.uid = 0
                    info.gid = 0
                    info.uname = ""
                    info.gname = ""
                    info.mtime = 0
                    if info.issym():
                        tar.addfile(info)
                        continue
                    # Keep the executable bit, normalise everything else.
                    if path.parent.name in ("bin", "sbin") or rel.endswith(".sh") or (info.mode & 0o111):
                        info.mode = 0o755
                    else:
                        info.mode = 0o644
                    with path.open("rb") as handle:
                        tar.addfile(info, handle)


def load_component(staging: Path, comp_dir: Path, rootfs_version: str) -> dict:
    meta_file = comp_dir / "component.json"
    meta = {}
    if meta_file.is_file():
        try:
            meta = json.loads(meta_file.read_text(encoding="utf-8"))
        except json.JSONDecodeError as exc:
            raise SystemExit(f"{meta_file} 不是合法 JSON: {exc}") from exc
    comp_id = str(meta.get("id") or comp_dir.name).strip()
    name = str(meta.get("name") or comp_id).strip()
    version = str(meta.get("version") or rootfs_version).strip()
    if not comp_id or "/" in comp_id:
        raise SystemExit(f"组件目录 {comp_dir} 的 id 非法: {comp_id!r}")
    return {"id": comp_id, "name": name, "version": version, "dir": comp_dir}


def main() -> int:
    parser = argparse.ArgumentParser(description="Package a GlassWeb rootfs and generate manifest.json")
    parser.add_argument("--staging", required=True, type=Path, help="directory with one sub-directory per component")
    parser.add_argument("--version", required=True, help="rootfs version, e.g. 1.0.0")
    parser.add_argument("--arch", required=True, help=f"device ABI: {', '.join(sorted(SUPPORTED_ARCHES))}")
    parser.add_argument("--base-url", required=True, help="URL where the output files will be hosted (no trailing slash)")
    parser.add_argument("--out", required=True, type=Path, help="output directory")
    parser.add_argument("--critical", default="", help="comma separated rootfs-relative critical binaries")
    parser.add_argument("--min-app-version", default="1.0.0")
    parser.add_argument("--notes", default="")
    args = parser.parse_args()

    if args.arch not in SUPPORTED_ARCHES:
        raise SystemExit(f"不支持的架构 {args.arch!r}，可选: {', '.join(sorted(SUPPORTED_ARCHES))}")
    staging: Path = args.staging.resolve()
    if not staging.is_dir():
        raise SystemExit(f"staging 目录不存在: {staging}")

    comp_dirs = sorted(p for p in staging.iterdir() if p.is_dir() and not p.name.startswith("."))
    if not comp_dirs:
        raise SystemExit(f"{staging} 下没有组件目录")

    components = [load_component(staging, comp_dir, args.version) for comp_dir in comp_dirs]
    seen: set[str] = set()
    for comp in components:
        if comp["id"] in seen:
            raise SystemExit(f"组件 id 重复: {comp['id']}")
        seen.add(comp["id"])
        bin_dir = comp["dir"] / "bin"
        if not bin_dir.is_dir() or not any(bin_dir.iterdir()):
            print(f"警告: 组件 {comp['id']} 没有 bin/ 目录或为空", file=sys.stderr)

    args.out.mkdir(parents=True, exist_ok=True)
    base_url = args.base_url.rstrip("/")
    manifest_components = []

    for comp in components:
        filename = f"{comp['id']}-{comp['version']}.tar.gz"
        archive_path = args.out / filename
        build_tar_gz(comp["dir"], archive_path)
        size = archive_path.stat().st_size
        sha = sha256_file(archive_path)
        manifest_components.append(
            {
                "id": comp["id"],
                "name": comp["name"],
                "version": comp["version"],
                "url": f"{base_url}/{filename}",
                "sha256": sha,
                "size": size,
                "filename": filename,
            }
        )
        print(f"  {comp['id']:<10} {comp['name']:<12} v{comp['version']:<10} {size / 1048576:8.2f} MB  {filename}")

    if args.critical.strip():
        critical = [item.strip().lstrip("/") for item in args.critical.split(",") if item.strip()]
    else:
        critical = []
        for candidate in ("bin/nginx", "bin/php-fpm", "bin/mariadbd"):
            if any((comp["dir"] / candidate).exists() for comp in components):
                critical.append(candidate)

    manifest = {
        "version": args.version,
        "arch": args.arch,
        "minAppVersion": args.min_app_version,
        "notes": args.notes or None,
        "criticalFiles": critical,
        "components": manifest_components,
    }
    if manifest["notes"] is None:
        manifest.pop("notes")

    manifest_path = args.out / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    total = sum(c["size"] for c in manifest_components)
    print(f"\nmanifest.json -> {manifest_path}")
    print(f"components: {len(manifest_components)}, total size: {total / 1048576:.2f} MB")
    print(f"criticalFiles: {', '.join(critical) if critical else '(none)'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
