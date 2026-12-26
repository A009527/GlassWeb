> 开发过程记录：文中出现的绝对路径为开发机上的工作目录，仓库内对应文件已整理到本目录或 tools/。

# notes-16kb：jniLibs 16 KB page 对齐静态检查

日期：2026-12-25 执行：夜半（dsh）。只读检查，未改动 `glassweb/` 任何文件。

## 结果

**46 / 46 个 jniLibs ELF 全部通过**：每个 `PT_LOAD` 段 `p_align = 0x4000`（16 KB），
且 `p_offset % p_align == p_vaddr % p_align`（ELF 对齐同余）满足。
检查对象：`glassweb/android/app/src/main/jniLibs/arm64-v8a/` 的全部 46 个业务库/可执行文件
（含 `libnginx.so`、`libphp-fpm.so`、`libphp.so`、`libbusybox.so`、`libmariadbd.so`、`libmariadb.so` 等
可执行文件，以及所有依赖 `.so`）。失败数 0。

## 方法

- 本机是 aarch64，NDK 自带的 `llvm-readelf` 位于
  `/opt/android-sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf`，
  是 x86_64 宿主二进制，本机无法直接执行；也没有安装 binutils。
- 因此用 Python 直接解析 ELF64 小端程序头（`e_phoff`/`e_phentsize`/`e_phnum`，取 `p_type == PT_LOAD`
  的 `p_offset`/`p_vaddr`/`p_align`），脚本 `scripts/check_16kb.py`，可重复运行：
  ```sh
  python3 scripts/check_16kb.py \
    /root/workspace/glassweb/android/app/src/main/jniLibs/arm64-v8a
  # 输出: checked 46 ELF files, failures: 0, requirement: PT_LOAD p_align >= 0x4000 and congruent
  ```
- 解析器已用宿主的 `/bin/ls` 对照验证能正确读出不同对齐值（非固定输出），不是空跑。

## 说明与边界

1. 静态检查通过只说明 ELF 段对齐满足 16 KB 页设备要求；Runtime 还需要在 16 KB 页设备/模拟器
   上实际安装启动验证（真机验证仍待做，当前测试机为 4 KB 页）。
2. APK 配置是 `extractNativeLibs=true` + `useLegacyPackaging=true`，lib 会在安装时解压到
   `nativeLibraryDir`，因此 APK zip 内本地库的 16 KB 压缩对齐不是本方案的执行阻碍；
   若以后改回 `extractNativeLibs=false`（不压缩、直接 mmap APK 内 .so），才需要同时检查 zip 对齐
   （`zipalign -P 16`）。
3. 本次只查 PT_LOAD 对齐（与 Claude 提出的口径一致），未检查段内重定位/`DT_RELR` 等其他
   16 KB 相关项；如果后续上 16 KB 设备遇到加载问题，再深入排查。
4. 相关脚本：`scripts/check_16kb.py`；前置产物说明见 `notes-mariadb.md`、`notes-optionA.md`。
