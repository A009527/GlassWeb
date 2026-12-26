# GlassWeb

Android 本地 Web 服务器套件（KSWEB 同类应用）：在手机上免 Root 运行 **Nginx + PHP-FPM + MariaDB**，
通过图形界面一键启停服务、管理站点文件、查看实时日志、执行 rootfs 内的受限命令，并用浏览器访问本机托管的网站。

- **UI**：Flutter（Dart），全局液态玻璃（Liquid Glass）视觉风格
- **原生能力**：Kotlin `server_engine` 模块，通过 MethodChannel / EventChannel 与 Flutter 通信
- **布局**：底部导航 + 4 个页面（仪表盘 / 文件管理 / 日志与终端 / 设置）
- **品牌与启动**：液态玻璃球体应用图标（自适应图标）+ 开屏动画（品牌标、标题与 nginx · PHP · MariaDB 依次入场；遵循「减弱动态效果」设置）
- **运行时（方案 A）**：可执行文件（nginx、php-fpm、php、busybox、mariadbd 等，来自 Termux aarch64 开源包）以
  `lib*.so` 形式放在 `jniLibs` 随 APK 发布，安装后由系统解压到 `nativeLibraryDir` 执行（满足 Android 10+ W^X 限制）；
  **数据型 rootfs**（`share/mariadb`、`share/nginx`、初始化脚本等）以 `assets/rootfs/*.bin` 内置在 APK 中，
  首次启动自动校验 sha256 并安装，全程无需联网。也支持**从本地目录导入**（系统目录选择器，目录内含 `manifest.json`
  与组件包）或填写**网络镜像 URL**（支持断点续传）。详见 [docs/rootfs.md](docs/rootfs.md)

> 当前状态：Nginx 1.31.11 + PHP-FPM 8.5.14（静态内建 mysqli/pdo_mysql）+ MariaDB 13.1.2 + BusyBox 1.38 已全部集成，
> 并在本机 Android linker 下实跑通过（MariaDB 初始化、启动、设密码、TCP 登录与建库）。数据型 rootfs v1.0.1 样例在
> `dist/rootfs-data/`，部署时按 [docs/rootfs.md](docs/rootfs.md) 托管即可。

## 功能

| 模块 | 说明 |
| --- | --- |
| 仪表盘 | 运行中服务数、CPU/内存占用；四张服务卡片（Nginx / Apache / PHP-FPM / MariaDB：状态灯、端口、PID、启动/停止/重启、展开最近 20 行日志；Nginx/Apache 运行后卡片下方显示可点击地址，点按跳转浏览器）；全部启动 / 全部停止；**网站**列表（默认站点 + 自定义站点，可新增/删除、点击地址打开） |
| 文件管理 | 浏览站点根目录（`data/sites`）、新建文件/文件夹、重命名、删除、文本编辑（语法高亮）、导出 zip 到 `Downloads/GlassWeb`、通过系统文件选择器导入 zip / tar / tar.gz |
| 日志与终端 | Nginx / PHP-FPM / MariaDB 实时日志（每服务最多 600 行内存缓存 + 1 MB 轮转日志文件）；终端在 rootfs 环境中执行命令（30 秒超时，可取消） |
| 设置 | 端口配置（Nginx/Apache/PHP-FPM/MariaDB，1024–65535，互不冲突）、局域网访问（二次确认）、保持唤醒、减弱动态效果、主题、rootfs 版本/完整性校验/修复/回滚/换源、数据库 root 密码显示与复制、**辅助工具**（PhpMyAdmin、Adminer、Editor、端口路由、WebFace、更改数据库密码、No-IP 设置/更新 IP）、从本地目录导入 rootfs |
| 网站管理 | 可新增多个网站：名称、目录（`data/sites/<目录>`）、端口、服务器（Nginx 或 Apache）；保存后自动重生成配置并重启运行中的 Web 服务；删除只删配置不删文件 |
| 辅助工具 | PhpMyAdmin / Adminer 网页管理数据库（随 APK 内置，首次启动复制到站点目录）；WebFace 导航页；端口路由（Nginx 反向代理，`127.0.0.1:本地端口 → host:port`）；更改 MariaDB root 密码；No-IP 动态域名设置与更新 |
| FTP 服务器 | 仪表盘第 5 张服务卡片（默认端口 2121，用户 `glassweb`、随机密码可在「设置 → FTP 服务器」查看/修改），根目录为 `data/sites`，支持被动模式上传/下载/重命名/新建删除目录，LAN 开关同步生效 |
| 网站文件入口 | 「网站」区每个站点卡片右侧的文件夹按钮直接进入该站点的文件管理（文件页会定位到 `sites/<目录>`） |
| 首次引导 | 获取 manifest → 展示组件清单与大小 → 下载（断点续传）→ sha256 校验 → 解压 → 初始化（生成配置、初始化 MariaDB 数据目录、写入示例站点） |

## 架构

```
lib/
  main.dart / app/           应用入口、主题、AppGate（未安装 rootfs 时进入引导页）
  core/                      模型、EngineClient 抽象、Provider、格式化与校验工具
  features/
    onboarding/              引导页 + RootfsController（下载/修复/回滚/完整性）
    dashboard/               仪表盘 + ServicesController + statsProvider
    files/                   文件管理、编辑器、语法高亮
    logs/                    日志与终端 + LogsController
    settings/                设置页 + SettingsController
  widgets/glass/             液态玻璃组件库（GlassCard / GlassButton / GlassNavBar / GlassBackground …）
android/app/src/main/kotlin/com/glassweb/app/
  MainActivity.kt            注册插件、处理通知权限与文件选择结果
  engine/
    ServerEnginePlugin.kt    MethodChannel("glassweb/engine") + 三个 EventChannel
    ProcessManager.kt        进程启停/监控/日志泵/端口检测/孤儿进程清理
    RootfsManager.kt         manifest 获取、续传下载、sha256、解压、原子切换、回滚、数据库初始化
    ArchiveExtractor.kt      .zip / .tar / .tar.gz 解压（防路径穿越）
    ConfigGenerator.kt       生成 nginx.conf / php-fpm.conf / php.ini / my.cnf / 示例站点
    FileManager.kt           站点目录文件操作、导出 zip（MediaStore）、导入压缩包
    TerminalRunner.kt        受限终端
    ServerForegroundService.kt  前台服务 + 常驻通知（含“全部停止”操作）+ WakeLock
    SettingsStore.kt / LogBus.kt / ProcUtils.kt / RuntimeEnv.kt / EnginePaths.kt / Models.kt
tools/make_rootfs.py         把数据型 rootfs 组件目录打包成 .tar.gz 并生成 manifest.json
tools/prepare_jnilibs.py     把预编译 Android 二进制规范化进 jniLibs（版本化 soname 改名 + .dynstr 改写 + 依赖闭包校验）
android/app/src/main/jniLibs/arm64-v8a/   随 APK 发布的运行时二进制（当前：nginx / php-fpm / php / busybox + 36 个依赖库）
docs/                        rootfs 打包部署文档、兼容性说明、manifest 示例、第三方许可证（docs/licenses/termux/）
```

### 运行环境与数据目录

所有内容都位于应用私有目录（`/sdcard` 在 Android 上是 `noexec`，不能直接执行二进制）：

```
files/tools/             符号链接：BusyBox applet（sh、cat、sed…）与工具名（nginx、mariadb…）→ nativeLibraryDir
files/rootfs/            下载的数据型 rootfs（更新时旧版本移到 files/rootfs.prev/ 供回滚）
files/rootfs.next/       更新暂存目录
files/downloads/         组件包下载缓存（*.part 支持断点续传）
files/data/sites/        站点根目录（示例 index.php）
files/data/mysql/        MariaDB 数据目录（与 rootfs 分离，更新不丢数据）
files/data/conf/         自动生成的 nginx / php-fpm / php.ini / my.cnf
files/data/logs/         服务日志
files/data/tmp/          socket、pid、临时文件
files/data/home/         HOME
```

## 构建

环境要求：Flutter（stable，Dart 3.14+）、Android SDK（compileSdk 36，minSdk 26）、JDK 17。

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi   # 产物在 build/app/outputs/flutter-apk/
```

Kotlin 单元测试：

```bash
cd android && ./gradlew :app:testDebugUnitTest
```

> release 构建目前使用 debug 签名（见 `android/app/build.gradle.kts`），发布前请替换为正式签名。
>
> 说明：Flutter 只为 x86_64 Linux 主机提供 AOT 用的 `gen_snapshot`，因此**在 arm64 Linux/手机上构建 release APK 会失败**，
> 请在 x86_64 开发机或 CI 上构建 release。debug APK 可以直接在任意主机（包括 arm64）构建；debug 引擎库带有调试符号，
> APK 体积很大（约 1.4 GB），必要时可用 NDK 的 `llvm-strip` 裁剪 `libflutter.so` 等库后再用 `zipalign` + `apksigner` 处理。

## 品牌资源

- 图标与开屏素材由 `tools/generate_brand_assets.py` 生成（需要 Pillow）：
  `mipmap-*/ic_launcher.png`、`ic_launcher_round.png`、`ic_launcher_foreground.png`（自适应图标前景）、
  `drawable-xxxhdpi/launch_logo.png`（启动页 logo）与 `assets/brand/glassweb_mark.png`（Flutter 开屏动画用）。
- 自适应图标：`mipmap-anydpi-v26/ic_launcher{,_round}.xml` + `drawable/ic_launcher_background.xml`（渐变）+
  `res/values/colors.xml` 中的品牌色；Android 12+ 系统启动画面通过 `windowSplashScreenBackground` /
  `windowSplashScreenAnimatedIcon` 使用同一套图标与背景色。
- Flutter 开屏动画：`lib/features/splash/presentation/splash_screen.dart`，由 `AppGate` 在启动时至少展示
  `SplashScreen.introDuration`（1.75 s），引擎仍在加载时继续停留，之后淡入引导页或主页。

## 首次使用

1. 安装 APK 后首次启动会自动校验并安装 APK 内置的数据 rootfs，几秒后直接进入仪表盘（无需网络，没有引导页/开屏动画）。
2. 如需自定义数据包，在「设置 → rootfs 运行时」里使用「从本地目录导入」（把 `manifest.json` 与组件包放到同一目录，
   例如 `Download/GlassWeb-rootfs/`，在系统目录选择器中选中它；见 [docs/rootfs.md](docs/rootfs.md)），或在
   「更换镜像地址」里填写网络镜像 URL 后使用「修复 / 重装」。组件包默认也会打包进 APK
   （`assets/rootfs/*.bin`，见 `tools/bundle_rootfs.py`）。
3. 进入仪表盘，点击「全部启动」（MariaDB → PHP-FPM → Nginx），在浏览器中手动访问 `http://127.0.0.1:8080`；
   示例页应显示「MariaDB 已连接」。
4. 界面会向系统请求屏幕最高刷新率（60/90/120 Hz），并遵循系统「移除动画」设置（关闭动画时背景动画、状态脉冲与导航栏模糊会自动停用）。

## 安全模型

- 不申请 root，不执行任何提权操作；所有进程以应用自身 uid 运行
- 可执行文件来自 Termux 开源包（nginx BSD-2、PHP License、busybox GPL-2、MariaDB GPL-2 等），
  许可证与版权文件收集在 `docs/licenses/termux/`；再分发 APK 时请保留这些文件并遵守 GPL 组件的源码提供义务
- 默认只监听 `127.0.0.1`；开启局域网访问需要二次确认，并提示风险
- MariaDB 首次初始化时生成随机 root 密码（仅本地监听），并在 `localhost` / `127.0.0.1` 上设置
- rootfs 组件强制校验 sha256，失败即删除该包以便重新下载；关键文件哈希记录在 `rootfs/.glassweb-integrity.json`，可随时校验与修复
- 文件管理与解压均做路径归一化，拒绝 `..` 等越界路径
- 终端只执行 rootfs 内的 shell，权限与应用相同

## 已知限制

- **Android 10+ 的 W^X 限制**已通过方案 A（二进制进 jniLibs + `extractNativeLibs=true`）规避，详见
  [docs/runtime-compat.md](docs/runtime-compat.md)；仍保留 `-PglasswebTargetSdk=28` + `rootfs/bin` 的旧式回退路径。
  真机上 jniLibs 解压、`files/tools` 符号链接执行与 SELinux 行为尚未在设备上实测（本机无 ADB/Shizuku，仅通过本机 Android linker 实跑验证）。
- 当前 jniLibs 只含 arm64-v8a（`armeabi-v7a` 需要另行交叉编译）；依赖版本化 soname 需经 `tools/prepare_jnilibs.py` 规范化。
- APK 内置的数据 rootfs 组件以 `<filename>.bin` 命名（AAPT2 会自动解压 `.gz` 资源导致 sha256 变化，故避开 `.gz` 后缀）。
- 动态 PHP 扩展与 MariaDB 附加插件（`ha_*.so`）尚未验证（当前最小集合不需要：mysqli 静态内建、InnoDB 内建）。
  16 KB page 对齐静态检查通过（46/46 个 jniLibs ELF 的 PT_LOAD 段 p_align=0x4000，见
  `docs/dev-notes/notes-16kb.md`），但尚未在 16 KB 页设备上实测。
- proot 环境里 MariaDB 会因 bionic 主线程栈探测异常报 `Thread stack overrun`（引擎 my.cnf 故意不带该绕过项，原生 Termux 与真机不受影响）。
- 仅支持 Android；导入/导出使用系统文件选择器与 MediaStore（`Downloads/GlassWeb`）。
- 应用被强行停止或卸载后，进程会被系统清理；正常划掉任务卡片会停止全部服务。

## 测试

- Dart：`test/models_test.dart`（manifest 校验、模型解析、端口校验、字节格式化）、`test/widget_test.dart`（引导安装流程、导航切换、服务启停、全部启动，使用内存中的 `FakeEngineClient`）
- Kotlin：`android/app/src/test/.../EngineLogicTest.kt`（manifest 解析与拒绝非法输入、架构匹配、路径穿越防护、端口校验、配置生成含 `opcache.lockfile_path`/`extension_dir`/`plugin-dir`、/proc 解析、PAX 路径、zip/tar 解压与可执行位、`files/tools` 与 `rootfs/bin` 符号链接规则）
