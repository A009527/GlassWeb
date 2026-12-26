> 开发过程记录：文中出现的绝对路径为开发机上的工作目录，仓库内对应文件已整理到本目录或 tools/。

# Option A 设计：二进制进 jniLibs，数据型 rootfs 下载

状态：nginx / php-fpm(+mysqli) / busybox 最小集合已从 Termux aarch64 包解出并**实跑通过**；
MariaDB 为第二批，本文给出适配点。所有产物在 `/root/workspace/rootfs-prep/`。

## 0. 分层结论

| 类别 | 放哪 | 原因 |
| --- | --- | --- |
| 可执行文件（nginx、php-fpm、php、busybox、mariadbd、mariadb 等） | APK `jniLibs/arm64-v8a/lib*.so` → 运行时 `nativeLibraryDir` | targetSdk 29+ 禁止 `execve()` 应用可写目录；只有 APK native lib 目录可执行 |
| 可执行文件的依赖 `.so` | 同上（平铺） | 与二进制同目录，`DT_RUNPATH=$ORIGIN` + `LD_LIBRARY_PATH=nativeLibraryDir` |
| PHP 扩展 `.so`（未来需要动态扩展时） | 同上，但必须命名 `lib<ext>.so` | Android 只把 `lib*.so` 当 native lib 打包/解压 |
| MariaDB 插件 `.so` | 同上，但 Termux 插件名不带 `lib` 前缀（`ha_*.so`）→ 需要改名/显式加载方案，见 §1.4 | 同上 |
| 配置模板、站点模板、`share/mariadb` 消息文件/字符集/system tables、数据库 seed | 数据型 rootfs（下载） | 普通数据文件，不需要可执行位 |
| 初始化脚本（`mariadb-install-db` 等） | 数据型 rootfs 的 `bin/`，由 `libbusybox.so` 的 `sh` 执行 | 脚本不必是 native lib；引擎不 `exec` 脚本本身 |

## 1. jniLibs 清单与命名契约

### 1.1 命名契约（已在本机用 Android linker64 实测）

可执行文件必须改名为 `lib<name>.so`：

| jniLibs 文件名 | 来源（Termux 包内路径） | 用途 |
| --- | --- | --- |
| `libnginx.so` | nginx `bin/nginx` | Nginx 主程序 |
| `libphp-fpm.so` | php-fpm `bin/php-fpm` | PHP-FPM |
| `libphp.so` | php `bin/php` | PHP CLI（可选，终端/`php -v`；与 FPM 同一构建） |
| `libbusybox.so` | busybox `bin/busybox`（4320 字节的垫片） | BusyBox 入口；**真正的 applet 代码** |
| `libbusybox.so.1.38.0` | busybox `lib/libbusybox.so.1.38.0` | 被垫片加载的 BusyBox 实体，必须是这个名字 |
| `libmariadbd.so`、`libmariadb.so`、`libmy_print_defaults.so` 等（第二批） | mariadb `bin/*` | 同 `lib<name>.so` 规则 |

依赖库保持原名（都以 `lib` 开头），平铺在同一目录。例如 `libxml2.so.16`、`libssl.so.4`、
`libc++_shared.so`、`libicuuc.so.79`。当前共 **40 个文件**，完整清单/IP 来源/sha256 见
`jnilibs-staging/MANIFEST.txt` 与 `jnilibs-staging/BUILD-INFO.json`。

已处理的细节：
- 所有 ELF 的 `DT_RPATH/DT_RUNPATH` 从 `/data/data/com.termux/files/usr/lib` 改写为 `$ORIGIN`
  （`patchelf --set-rpath '$ORIGIN'`）。引擎仍应把 `nativeLibraryDir` 放进 `LD_LIBRARY_PATH`（主搜索路径）。
- ELF interpreter 全部为 `/system/bin/linker64`；`file`/`patchelf` 校验见 `notes-optionA.md`。
- 可执行文件与依赖都设为 `0755`。
- **只把 `lib*.so` 放进 jniLibs**：AGP 只会把 `*.so` 打进 APK 并解压到 `nativeLibraryDir`，
  非 `lib` 前缀或非 `.so` 文件不会被当作 native lib。

### 1.2 为什么不用 filesDir 里的二进制

见 `glassweb/docs/runtime-compat.md`：targetSdk 29+ 的 W^X 规则只允许从 `nativeLibraryDir`
执行。保留 `filesDir/rootfs/bin` 回退只用于 `-PglasswebTargetSdk=28` 的侧载包。
对应地需要 `android:extractNativeLibs="true"`（AGP 9：`packaging { jniLibs { useLegacyPackaging = true } }`），
让 APK 里的 `lib/arm64-v8a/*.so` 真正解压到磁盘而不是以未压缩形式加载。

### 1.3 PHP 扩展现状（好消息）

Termux 的 PHP 8.5.14 是**单二进制静态编译**，下面的扩展已内建，不需要额外 `.so`：
`mysqli`、`mysqlnd`、`pdo_mysql`、`curl`、`openssl`、`mbstring`、`intl`、`zip`、`sqlite3`、`FFI` 等
（`php -m` 实测）。因此：
- 示例站点的 `mysqli_connect` 可用（已通过 nginx → php-fpm 实测，见 notes）。
- php.ini 不需要 `extension=mysqli`；`extension_dir` 指向 `nativeLibraryDir` 即可（为将来扩展预留）。
- 若将来加动态扩展：`.so` 必须命名 `lib<ext>.so` 放 jniLibs，并在 php.ini 写
  `extension=lib<ext>.so`（或让引擎生成对应配置）——**此路径未在真机验证**。

### 1.4 MariaDB（第二批）待适配点

Termux `mariadb 2:13.1.2-2`：二进制在 `bin/mariadbd`、`bin/mariadb`、`bin/my_print_defaults`、
`bin/resolveip`、`bin/mariadb-install-db`（POSIX sh 脚本）等；插件在 `lib/mysql/plugin/*.so`；
数据在 `share/mariadb/`（已作为数据组件打进 `dist-data`）。需要注意：

1. **可执行文件按 `lib<name>.so` 进 jniLibs**：`libmariadbd.so`、`libmariadb.so`、
   `libmy_print_defaults.so`、`libresolveip.so` 等（与 nginx 同规则）。
2. **脚本不能直接 exec**：`mariadb-install-db` 的 shebang 是
   `#!/data/data/com.termux/files/usr/bin/sh`。放入 rootfs 前应改写为 `#!/bin/sh`（或由引擎用
   BusyBox `sh` 显式执行）。脚本会按名字找 `my_print_defaults`、`resolveip` 和 `mariadbd`
   （在 `$basedir/bin` 下），所以引擎需在 rootfs/bin 建符号链接：
   `mariadbd -> <nativeLibraryDir>/libmariadbd.so`、
   `my_print_defaults -> .../libmy_print_defaults.so`、`resolveip -> .../libresolveip.so`、
   `mariadb -> .../libmariadb.so` 等；`PATH` 需含 rootfs/bin 与 nativeLibraryDir。
3. **脚本里的 Termux 硬编码路径**（`build/termux-raw/.../bin/mariadb-install-db`）：
   - `--basedir` 分支：`mysqld="$basedir//data/data/com.termux/files/usr/bin/mariadbd"`
     → 应改为 `mysqld="$basedir/bin/mariadbd"`；
   - 无 basedir 分支整段 `/data/data/com.termux/files/usr/...` → 不会走（引擎传 `--basedir`）；
   - `plugindir="$basedir/lib/mysql/plugin"`，而 `ConfigGenerator.myCnf()` 目前写
     `lib/mariadb/plugin` → 二者对齐其一（建议引擎在 rootfs 建 `lib/mariadb/plugin`
     指向 nativeLibraryDir，或把插件放 `lib/mysql/plugin` 数据目录）。**均未验证。**
4. **插件**：InnoDB 等核心引擎在 Termux 包里通常是内建/静态的（`ha_*.so` 只是附加引擎）；
   最小可用可能不需要任何插件。插件 `.so` 名字不带 `lib` 前缀，不能直接进 jniLibs，
   需要改名 `lib<name>.so` 并确认 MariaDB 能按新文件名加载（或改用 `plugin-load-add` 显式路径）。
   **第二批要实测**。
5. `share/mariadb` 已就位（errmsg.sys、charsets、system tables SQL 等），`--basedir=<rootfs>` 时
   脚本会读 `$basedir/share/mariadb`。

## 2. 数据型 rootfs（可下载）

已用 `glassweb/tools/make_rootfs.py` 生成 `dist-data/`（v1.0.0，arch=arm64-v8a）：

| 组件 id | 版本 | 内容 | 关键文件（criticalFiles） |
| --- | --- | --- | --- |
| `nginx-data` | 1.31.11 | `share/nginx/*`（mime.types、fastcgi_params、scgi_params、uwsgi_params、koi/win 编码表） | `share/nginx/mime.types`、`share/nginx/fastcgi_params` |
| `mariadb-data` | 13.1.2 | `share/mariadb/**`（errmsg.sys、charsets、system tables SQL、fill_help_tables 等） | `share/mariadb/english/errmsg.sys`、`share/mariadb/charsets/Index.xml`、`share/mariadb/mariadb_system_tables.sql` |

- manifest 完全沿用 v1 字段：`version`、`arch`、`minAppVersion`、`notes`、`criticalFiles`、
  `components[{id,name,version,url,sha256,size,filename}]`。**没有新增字段**，v1 引擎可直接解析。
- `dist-data/manifest.json`：base-url 为 `https://mirror.example.com/glassweb/rootfs/1.0.0`（示例）。
- `dist-data/manifest.local.json`：同内容，URL 改为 `http://127.0.0.1:18080/<filename>`，用于本地镜像测试。
- 站点的 `index.php` 由引擎 `ensureSampleSite()` 生成，不放在数据 rootfs。
- 数据组件没有 `bin/`，`make_rootfs.py` 会打印一条警告（无害）。
- 每个组件的版本在 staging 目录的 `component.json` 里；脚本按约定把 `component.json`
  排除出 tar.gz、只写进 manifest（`component.version`）。

## 3. 引擎侧接口约定（需要改的源码点，不由我改）

### 3.1 二进制解析（`RuntimeEnv.resolveBinary` / `ProcessManager.binaryOf`）

`nativeLibraryDir` 优先，`rootfs/bin` 回退：

```
nginx     : <nativeLibraryDir>/libnginx.so   || <rootfs>/bin/nginx
php-fpm   : <nativeLibraryDir>/libphp-fpm.so || <rootfs>/bin/php-fpm
mariadbd  : <nativeLibraryDir>/libmariadbd.so|| <rootfs>/bin/mariadbd
mariadb   : <nativeLibraryDir>/libmariadb.so || <rootfs>/bin/mariadb
php CLI   : <nativeLibraryDir>/libphp.so     || <rootfs>/bin/php
busybox   : <nativeLibraryDir>/libbusybox.so（经 §3.3 的符号链接调用）
```

`nativeLibraryDir` 运行时取 `context.applicationInfo.nativeLibraryDir`（不要硬编码路径）。

### 3.2 环境变量（`RuntimeEnv.build`）

```
nativeLib   = nativeLibraryDir
toolsDir    = <filesDir>/tools                 # 符号链接目录，见 §3.3
PATH        = <rootfs>/bin:<toolsDir>:<nativeLib>:/system/bin:/system/xbin
LD_LIBRARY_PATH = <nativeLib>:<rootfs>/lib:<rootfs>/lib64:<rootfs>/usr/lib:<rootfs>/usr/lib64
TMPDIR      = <data>/tmp      HOME = <data>/home      PREFIX = <rootfs>
LANG        = C.UTF-8
GLASSWEB_DB_HOST/PORT/USER/PASS  （已有）
```

`LD_LIBRARY_PATH` 里 **nativeLibraryDir 放最前**；依赖已平铺、RUNPATH 已是 `$ORIGIN`。

### 3.3 BusyBox 调用约定（重要）

实测：`<nativeLibraryDir>/libbusybox.so` 的 basename 决定 applet；直接
`libbusybox.so sh -c ...` 会报 `libbusybox.so: applet not found`（因为 basename 不是 applet 名，
也不是 `busybox`）。可行做法（本机已用 proot 文件系统验证）：

1. 首次初始化时在 `<filesDir>/tools/` 建立符号链接：
   `sh`、`ash`、以及脚本可能用到的 applet（`cat`、`cp`、`mv`、`rm`、`mkdir`、`rmdir`、`chmod`、
   `chown`、`ln`、`sleep`、`sed`、`grep`、`awk`、`basename`、`dirname`、`head`、`tail`、`tr`、
   `date`、`touch`、`test`、`[`、`true`、`false`、`env`、`echo`、`id`、`uname`、`kill` 等），
   全部指向 `<nativeLibraryDir>/libbusybox.so`。
2. 调用：`<toolsDir>/sh <script> [args]` 或 `<toolsDir>/sh -c '<cmd>'`。
   符号链接 basename 为 `sh` 时 BusyBox 正确进入 sh applet（实测 `echo`、`uname -m` 正常）。
3. 备用：直接 `ProcessBuilder("/system/bin/sh", script)`（系统 toybox sh）；不依赖 BusyBox 但能力较弱。
4. **未验证**：真机上从应用数据目录执行符号链接到 nativeLibraryDir 的 SELinux 检查。按现有
   资料，exec 检查的是解析后的目标 inode（apk_lib_file），应可行，但需要一次真机验证。
   若失败，可改为把脚本写成 `lib*.so` 不是办法，或走 `/system/bin/sh` 备用路径。

`mariadb-install-db` 等脚本由引擎用 `tools/sh <rootfs>/bin/<script>` 调用（不走 shebang）。
第二次批的脚本需要先按 §1.4 改 shebang/硬编码路径（建议在 staging 构建脚本里做，不手改产物）。

### 3.4 php.ini（必须加一行，否则 php-fpm 起不来）

Termux 的 PHP 在 opcache 初始化时硬编码 `$PREFIX/tmp` 作为锁文件目录（与 `sys_temp_dir` 无关）。
实测在 `php.ini` 加：

```ini
opcache.lockfile_path = "<tmpDir>"
```

后 `php-fpm -t` 通过、`-F` 启动成功，nginx 反代返回 `mysqli=yes`。
（`opcache.enable=0` 也能绕过该错误，但推荐显式 lockfile_path；**这项必须改 `ConfigGenerator.phpIni()`**。）
`extension_dir` 建议继续指向 nativeLibraryDir（当前 Termux PHP 的 mysqli 静态内建，不依赖它）。
`sys_temp_dir` 已有，保留。

### 3.5 nginx 启动参数

建议在现有参数后加 `-e <logsDir>/nginx-error.log`（nginx 1.31.11 支持，已实测）：
不加时，nginx 启动前会先尝试打开编译期默认的
`/data/data/com.termux/files/usr/var/log/nginx/error.log` 并打印一条 `[alert] could not open error log file`；
加上 `-e` 后告警消失，日志落到应用自己的 logs 目录。

现有参数保持不变：`-p <rootfs> -c <nginx.conf> -g "daemon off;"`。

### 3.6 测试/本地镜像

```sh
# 本地支持 Range 的静态服务（已实现 scripts/serve_range.py）
python3 scripts/serve_range.py --dir dist-data --port 18080
# manifest.local.json 里 url 即 http://127.0.0.1:18080/<filename>
# 已验证：Range: bytes=0-99 -> 206 + Content-Range，摘取长度 100
```

`scripts/smoke-test.sh` 可重复跑真二进制冒烟测试（nginx -t + php-fpm -t + 启动 + HTTP 请求）。

## 4. 验证矩阵

| 项 | 方式 | 结果 |
| --- | --- | --- |
| aarch64 bionic ELF、interpreter=/system/bin/linker64、NEEDED 闭包、exec 位 | `scripts/verify_staging.py` | 通过（40 文件） |
| `nginx -v` / `nginx -t`（含 engine 同形配置） | `scripts/smoke-test.sh` | 通过 |
| `php-fpm -v`（会打印一次 opcache 锁错误，退出码不受影响）/ `-t` | `scripts/smoke-test.sh` | `-t` 通过；带 `-R` 只为 proot 里以 root 跑 |
| BusyBox sh 经符号链接执行 shell 命令 | `scripts/smoke-test.sh` | 通过 |
| nginx → php-fpm 端到端 `mysqli` 检查 | `scripts/smoke-test.sh` | 返回 `hello from php-fpm mysqli=yes` |
| `nginx -e` 消除默认 error_log 告警 | 手工 | 通过 |
| MariaDB 可执行/初始化脚本/插件 | — | **未验证（第二批）** |
| 真机 jniLibs 解压、符号链接执行、SELinux | — | **未验证（需装 APK 后测）** |
| 动态 PHP 扩展加载 | — | **未验证（当前不需要）** |

## 5. 风险与后续

1. **16 KB page 设备**：当前测试机内核为 4K 页；上 16 KB 页设备前需检查 Termux ELF 的段对齐
   （`patchelf`/`readelf` 对齐检查，未做）。本机暂不阻塞。
2. **residual Termux 路径**：14 个 ELF 里仍有 `/data/data/com.termux/...` 字符串（主要是编译期默认
   路径）。对 nginx/php 已通过显式参数/配置避开；其余（openssl 默认配置、libcurl、sqlite 等）
   目前不触发。清单见 `jnilibs-staging/RESIDUAL-TERMUX-PATHS.txt`。
3. **MariaDB 第二批工作量**：脚本改写、符号链接、插件加载、初始化实测，预计是本项目剩余最大风险。
4. `libphp.so`（CLI）约 24 MB；如果 APK 体积敏感且终端页不要求 `php -v`，可先不带 CLI，
   只带 `libphp-fpm.so`（同样约 24 MB，无法省）。当前 staging 已包含 CLI，可由构建脚本开关。
