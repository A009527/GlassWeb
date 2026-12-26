#!/usr/bin/env bash
# Strip the huge debug engine libs from a debug APK, re-align and re-sign it.
# On an arm64 host the NDK llvm-objcopy is x86_64, so it is run via qemu-x86_64-static.
#
#   tools/package_debug_apk.sh
#
# Input : build/app/outputs/flutter-apk/app-debug.apk
# Output: dist/GlassWeb-debug-arm64-stripped.apk
set -euo pipefail
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$ROOT/build/app/outputs/flutter-apk/app-debug.apk"
OUT_DIR="$ROOT/dist"
OUT="$OUT_DIR/GlassWeb-debug-arm64-stripped.apk"
BUILD_TOOLS="${BUILD_TOOLS:-/opt/android-sdk/build-tools/36.0.0}"
OBJCOPY="${OBJCOPY:-/opt/android-sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-objcopy.real}"
QEMU="${QEMU:-/usr/bin/qemu-x86_64-static}"
WORK=$(mktemp -d /tmp/glassweb-apk.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

[ -f "$SRC" ] || { echo "missing $SRC (run: flutter build apk --debug)" >&2; exit 1; }
mkdir -p "$OUT_DIR"

python3 - "$SRC" "$WORK/app-unsigned.apk" "$WORK" "$QEMU" "$OBJCOPY" <<'PY'
import os, sys, zipfile
src, dst, work, qemu, objcopy = sys.argv[1:6]
strip_bins = ["libflutter.so", "libVkLayer_khronos_validation.so"]
with zipfile.ZipFile(src) as z, zipfile.ZipFile(dst, "w") as out:
    for info in z.infolist():
        # GlassWeb is arm64-only (jniLibs ships arm64-v8a); drop the debug
        # engine copies for other ABIs to keep the APK small.
        if info.filename.startswith("lib/") and not info.filename.startswith("lib/arm64-v8a/"):
            continue
        data = z.read(info.filename)
        base = os.path.basename(info.filename)
        if info.filename.startswith("lib/") and base in strip_bins:
            tmp = os.path.join(work, base)
            open(tmp, "wb").write(data)
            rc = os.system(f"'{qemu}' '{objcopy}' --strip-unneeded '{tmp}' '{tmp}.stripped'")
            if rc != 0:
                raise SystemExit(f"strip failed for {info.filename}")
            data = open(tmp + ".stripped", "rb").read()
            print("stripped", info.filename, round(len(data) / 1e6, 1), "MB")
            out.writestr(info.filename, data, compress_type=info.compress_type)
        else:
            out.writestr(info, data)
PY

"$BUILD_TOOLS/zipalign" -f -P 16 4 "$WORK/app-unsigned.apk" "$WORK/app-aligned.apk"
"$BUILD_TOOLS/apksigner" sign \
  --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --key-pass pass:android \
  --out "$WORK/app-stripped.apk" "$WORK/app-aligned.apk"
"$BUILD_TOOLS/apksigner" verify "$WORK/app-stripped.apk"
"$BUILD_TOOLS/zipalign" -c -P 16 4 "$WORK/app-stripped.apk"
cp "$WORK/app-stripped.apk" "$OUT"
echo "OK -> $OUT ($(du -h "$OUT" | cut -f1))"
