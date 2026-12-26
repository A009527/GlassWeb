# Android 10+ 运行时兼容性说明

## 现象

在 Android 10（API 29）及更高版本上，`targetSdk ≥ 29` 的应用会被 SELinux 策略（`untrusted_app_29` 等域）
限制：**无法 `exec`/加载位于应用可写目录（例如 `/data/user/0/<包名>/files/`）中的可执行文件**。
典型日志：

```
avc: denied { execute } for path="/data/user/0/com.glassweb.app/files/rootfs/bin/nginx"
  scontext=u:r:untrusted_app_29 ... tclass=file
```

这会导致 `ProcessManager.start()` 抛出 `Permission denied`，Nginx / PHP-FPM / MariaDB 无法启动。

这不是 GlassWeb 自身代码的问题，而是 Android 平台对本地服务器类应用（KSWEB、Termux 等）的通用限制：
Termux 的 Google Play 版本长期停留在 `targetSdk 28` 也是为了规避该限制。

## 当前实现：方案 A（推荐，默认）

项目已按方案 A 实现：可执行文件（`libnginx.so`、`libphp-fpm.so`、`libmariadbd.so`、`libbusybox.so` 及依赖库）
随 APK 放在 `android/app/src/main/jniLibs/arm64-v8a/`，清单设置 `android:extractNativeLibs="true"`
（Gradle：`packaging.jniLibs.useLegacyPackaging = true`），安装后系统把它们解压到 `nativeLibraryDir`，
应用只从该目录执行二进制（BusyBox applet / mariadb 客户端等需要 argv[0] 的工具通过 `files/tools/` 符号链接调用）。
首次启动下载的 rootfs 只包含数据文件（`share/mariadb`、`share/nginx`、初始化脚本等），不再包含需要执行的 ELF。

引擎仍保留 `rootfs/bin` 回退查找顺序，所以下面的 targetSdk 28 兼容构建（方案 B，旧式"下载式 rootfs 含二进制"）
继续可用。

## 兼容构建（targetSdk 28）

`android/app/build.gradle.kts` 支持通过 Gradle 属性覆盖 targetSdk：

```kotlin
targetSdk = (project.findProperty("glasswebTargetSdk") as String?)?.toIntOrNull() ?: 35
```

构建一个用于真机本地运行的兼容 APK：

```bash
# 方式 A：Gradle 环境变量（无需改文件）
ORG_GRADLE_PROJECT_glasswebTargetSdk=28 flutter build apk --debug

# 方式 B：写进 android/gradle.properties（不要提交到版本库）
echo 'glasswebTargetSdk=28' >> android/gradle.properties
flutter build apk --release --split-per-abi
```

> 如果当前 Flutter 版本不接受 `ORG_GRADLE_PROJECT_` 前缀变量，请直接用方式 B 或
> `cd android && ./gradlew assembleRelease -PglasswebTargetSdk=28`。

注意：

- `targetSdk 28` 的 APK 无法上架 Google Play（新应用要求较新的 targetSdk），只适合自用/侧载分发；
- 在 targetSdk 28 下，Android 10+ 的系统仍允许执行应用私有目录内的二进制（与 Termux F-Droid 版一致）；
- Android 14+ 对 `targetSdk < 34` 应用的后台限制更严格，前台服务通知需要保持开启（本应用已使用 Foreground Service + 常驻通知）。

## 其他可行方向（需要额外原生工作）

1. 把体积小、固定的 ELF 载入器/prctl 风格的启动器以 `lib*.so` 形式放进 APK 的 `lib/<abi>/`
   （APK 的 native lib 目录始终可执行），再由它在应用私有目录中加载/运行 rootfs 文件；
   但 SELinux 校验的是被执行的 inode，直接 `exec` rootfs 文件仍会被拒绝，通常需要配合 `memfd_create` 等技巧，
   改造成本和风险都较高。
2. 使用 `proot` 类工具（同样以 `lib*.so` 打包）：在无 root 情况下用 ptrace 模拟 rootfs，但性能损耗明显，
   且在部分 ROM 上 ptrace 受限。
3. 关注未来 Android 版本对本地服务器类应用的政策变化；如有官方白名单机制可迁移。

在实现上述方案前，推荐使用 `targetSdk 28` 兼容构建在真机上运行。
