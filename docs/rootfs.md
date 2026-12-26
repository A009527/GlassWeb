# rootfs 与二进制打包指南（方案 A：二进制进 jniLibs，数据型 rootfs 下载）

GlassWeb 在 Android 10+ 上遵循 W^X 限制：只有 APK 的 nativeLibraryDir 里的代码可以执行，
应用可写目录（`filesDir`）里的二进制**不能**直接 `exec`（详见 [runtime-compat.md](runtime-compat.md)）。
因此运行时分成两层：

| 层 | 内容 | 来源 |
| --- | --- | --- |
| **代码层**（随 APK 发布） | 可执行文件 nginx / php-fpm / php / busybox / mariadbd / mariadb 及其依赖 `.so`，以 `lib*.so` 命名放在 `android/app/src/main/jniLibs/arm64-v8a/` | 构建 APK 时打包，安装后解压到 `nativeLibraryDir` |
| **数据层**（首次启动下载） | `share/mariadb`、`share/nginx`、初始化脚本等普通数据文件，由 `manifest.json` 描述的组件包提供 | 解压到 `filesDir/rootfs/` |

`android/app/build.gradle.kts` 里的 `packaging.jniLibs.useLegacyPackaging = true` 与清单里的
`android:extractNativeLibs="true"` 保证 `lib*.so` 会被解压到磁盘的 nativeLibraryDir。

当前仓库自带的 jniLibs 来自 [Termux 官方 aarch64 仓库](https://packages.termux.dev/)（nginx 1.31.11、
PHP 8.5.14 含静态内建的 mysqli/pdo_mysql、busybox 1.38.0 及 36 个依赖库），使用与再分发须遵守各组件许可证，
版权文件收集在 [docs/licenses/termux/](licenses/termux/)。**未使用 KSWEB 的二进制或资源。**

## 1. jniLibs 命名契约

| 用途 | jniLibs 文件名 | 备注 |
| --- | --- | --- |
| Nginx | `libnginx.so` | 启动参数 `-p <rootfs> -c <conf>/nginx.conf -e <logs>/nginx-error.log -g "daemon off;"` |
| PHP-FPM | `libphp-fpm.so` | `-y <conf>/php-fpm.conf -c <conf>/php.ini -F` |
| PHP CLI（可选） | `libphp.so` | 终端里 `php -v` 等 |
| BusyBox | `libbusybox.so` + `libbusybox_*.so` | BusyBox 按 argv[0] 选 applet，必须经 `files/tools/<applet>` 符号链接调用 |
| MariaDB | `libmariadbd.so`、`libmariadb.so`、`libmy_print_defaults.so`、`libresolveip.so`（+ 9 个依赖库） | 客户端按 argv[0] 区分 mariadb/mysql，引擎通过 `files/tools/mariadb` 链接调用；不需要任何插件（InnoDB 内建） |
| 依赖库 | `lib*.so`（平铺） | 版本号型 soname 需改名（见下） |

**两个关键细节**（`tools/prepare_jnilibs.py` 自动处理，集成新二进制时请直接用它）：

1. **文件名必须以 `.so` 结尾**：Android 只解压 `lib*.so` 形式的 native lib。Termux 的
   `libz.so.1`、`libssl.so.4`、`libbusybox.so.1.38.0` 等需要改名为 `libz_1.so`、`libssl_4.so`、
   `libbusybox_1_38_0.so` 等；同时必须把每个 ELF `.dynstr` 里的旧名**原地改写**（这同时修正
   `DT_NEEDED`、`DT_SONAME` 和 `DT_VERNEED` 的 `vn_file`，只改 `DT_NEEDED` 会被 bionic linker
   以 `cannot find ... from verneed` 拒绝）。
2. **`DT_RUNPATH` 统一为 `$ORIGIN`**，并且引擎会把 `nativeLibraryDir` 放在 `LD_LIBRARY_PATH` 最前。

```bash
# 把新的 Termux 包整理进项目（重命名版本化 soname、改写 .dynstr、校验依赖闭包）
python3 tools/prepare_jnilibs.py \
  --src <已收集并初始化的 staging 目录> \
  --dest android/app/src/main/jniLibs/arm64-v8a
```

## 2. 数据型 rootfs

数据组件用根目录下的目录结构组织（每个组件一个子目录），用 `tools/make_rootfs.py` 打包：

```
staging-data/
  nginx-data/            # component.json: {"id":"nginx-data","name":"Nginx data","version":"1.31.11"}
    share/nginx/mime.types
    share/nginx/fastcgi_params
    ...
  mariadb-data/          # component.json: {"id":"mariadb-data","name":"MariaDB data","version":"13.1.2"}
    share/mariadb/english/errmsg.sys
    share/mariadb/charsets/...
    share/mariadb/mariadb_system_tables.sql
    bin/mariadb-install-db        # 脚本，由 BusyBox sh 执行（第二批）
```

```bash
python3 tools/make_rootfs.py \
  --staging staging-data/ \
  --version 1.0.0 \
  --arch arm64-v8a \
  --base-url https://mirror.example.com/glassweb/rootfs/1.0.0 \
  --critical share/nginx/mime.types,share/mariadb/english/errmsg.sys \
  --out dist-data/
```

- `manifest.json` 字段与 v1 相同：`version`、`arch`、`minAppVersion`、`notes`、`criticalFiles`、
  `components[{id,name,version,url,sha256,size,filename}]`（示例见 [manifest.example.json](manifest.example.json)）。
- 应用会读取/下载、校验 sha256、解压到 `files/rootfs/`；`criticalFiles` 缺失会报错。
- **加载来源有三种**（优先级从高到低）：
  1. **APK 内置**（默认）：`android/app/src/main/assets/rootfs/` 放 `manifest.json` 和组件包，组件包文件名加 `.bin`
     后缀（例如 `nginx-data-1.31.11.tar.gz.bin`）——AAPT2 会自动 gunzip 以 `.gz` 结尾的资源并改名，加 `.bin`
     可保持字节与 sha256 不变。用 `tools/bundle_rootfs.py` 从 dist 目录同步到 assets。首次启动自动安装，无需联网。
  2. **本地目录导入**：设置页「rootfs 运行时 → 从本地目录导入」用系统目录选择器（SAF）选一个含 `manifest.json`（或
     `manifest.local.json`）与组件包的目录（如 `Download/GlassWeb-rootfs/`），组件按 `filename` 读取并校验 sha256。
  3. **网络镜像**：设置页「更换镜像地址」填写 HTTP(S) 的 `manifest.json` 地址，配合「修复 / 重装」使用，支持断点续传（Range）。
- 站点示例页（`data/sites/index.php`）由引擎生成，不需要放进数据包。
- 本地测试可用带 Range 支持的静态服务（例如 `python3 tools/serve_range.py --dir dist-data --port 18080`），
  并把 manifest 里的 URL 指向 `http://127.0.0.1:18080/<filename>`（同机手机可访问）。

## 3. 引擎在运行时做了什么

1. 启动时创建 `files/tools/` 符号链接（`sh`、`cat`、`sed`… → `libbusybox.so`；`nginx`、`php-fpm`、
   `mariadb`、`mariadbd`… → 对应 `lib*.so`），并在 `files/rootfs/bin/` 建立 `mariadbd`、`mariadb`、
   `my_print_defaults`、`resolveip` 等符号链接供 `mariadb-install-db` 脚本使用（不覆盖 rootfs 里已有的真实文件）。
2. 生成配置到 `files/data/conf/`：
   - `nginx.conf`：内联 MIME 类型，临时目录全部在 `data/tmp`，`fastcgi_pass 127.0.0.1:<phpPort>`；
   - `php.ini`：`extension_dir = <nativeLibraryDir>`、`opcache.lockfile_path = <data/tmp>`（必须，否则
     Termux PHP 会因 `$PREFIX/tmp` 不存在而启动失败）；
   - `php-fpm.conf`、`my.cnf`（`plugin-dir = <nativeLibraryDir>` 若存在插件，`lc-messages-dir = rootfs/share/mariadb`）。
3. 启动服务时环境变量：

```
PATH=<rootfs>/bin:<files>/tools:<nativeLibraryDir>:/system/bin:/system/xbin
LD_LIBRARY_PATH=<nativeLibraryDir>:<rootfs>/lib:<rootfs>/lib64:<rootfs>/usr/lib:<rootfs>/usr/lib64
TMPDIR=<data>/tmp  HOME=<data>/home  PREFIX=<rootfs>
GLASSWEB_DB_HOST=127.0.0.1  GLASSWEB_DB_PORT=<端口>  GLASSWEB_DB_USER=root  GLASSWEB_DB_PASS=<随机密码>
```

4. 服务解析顺序：`nativeLibraryDir/lib<name>.so` 优先，其次 `rootfs/bin/<name>`（后者只用于
   targetSdk 28 兼容构建的旧式 rootfs 包）。
5. MariaDB 首次初始化（rootfs 包含 `share/mariadb` 且 `data/mysql/mysql` 不存在时）：
   用 BusyBox `sh` 执行数据包里的 `bin/mariadb-install-db --basedir=<rootfs> --datadir=<data/mysql>
   --auth-root-authentication-method=normal --skip-test-db`，再启动临时实例，设置随机 root 密码
   （`localhost` 与 `127.0.0.1`）并创建 `app` 数据库。脚本里的 Termux 硬编码路径需在打包前改写（见下）。

## 4. MariaDB 集成要点

- jniLibs：`libmariadbd.so`、`libmariadb.so`、`libmy_print_defaults.so`、`libresolveip.so` 及依赖闭包
  （`libandroid-support.so`、`libc++_shared.so`、`libcrypt.so`、`libcrypto_4.so`、`libedit.so`、
  `libncursesw_6.so`、`libpcre2-8.so`、`libssl_4.so`、`libz_1.so`），已用 `tools/prepare_jnilibs.py` 规范化；
- `mariadb-install-db` 脚本放在数据组件 `mariadb-data/bin/`（shebang `#!/bin/sh`、`--basedir` 分支的
  `mariadbd` 路径改为 `$basedir/bin/mariadbd`、`/data/data/com.termux` 残留为 0），由 `tools/sh` 执行；
- 引擎在 `rootfs/bin/` 建 `mariadbd`、`mariadb`、`my_print_defaults`、`resolveip` 等链接供脚本使用；
- `my.cnf` 的 `plugin-dir` 指向 nativeLibraryDir（或 rootfs 下的插件目录），当前无插件也能运行（InnoDB 内建，
  日志里只有 `Plugin 'FEEDBACK' is disabled` 提示）；
- root 密码：Termux 的 `mysql_system_tables_data.sql` 预置了空密码的 `root@127.0.0.1` 与 `root@::1`，
  因此引擎的引导 SQL 对每个账号都先 `CREATE USER IF NOT EXISTS` 再 `ALTER USER ... IDENTIFIED BY ...`，
  最后建 `app` 库并 `FLUSH PRIVILEGES`（见 `RootfsManager.bootstrapSql`，有单测覆盖）；
- proot 环境下 bionic 主线程栈探测异常会让 MariaDB 报 `Thread stack overrun`，这只是 proot 现象，
  引擎的 my.cnf 不包含绕过项（`thread_stack`/`thread_handling`），真机不需要。

## 5. 自检清单

- [ ] `python3 tools/prepare_jnilibs.py ...` 输出 `dependency closure OK`
- [ ] 本机（Android linker）能跑：`LD_LIBRARY_PATH=android/app/src/main/jniLibs/arm64-v8a android/app/src/main/jniLibs/arm64-v8a/libnginx.so -v`
- [ ] `libphp-fpm.so -y <fpm.conf> -c <php.ini> -t` 输出 `test is successful`（proot 里以 root 跑需加 `-R`，真机不要加）
- [ ] `tools/make_rootfs.py` 的 sha256/size 与产物一致；manifest 可被应用解析
- [ ] `tools/bundle_rootfs.py` 同步后，APK 的 `assets/rootfs/*.bin` 内容 sha256 与 manifest 一致（`unzip -p` 校验）
- [ ] 真机安装后仪表盘能启动全部服务，浏览 `http://127.0.0.1:8080` 显示示例页；
      若 `exec` 被 SELinux 拒绝，请确认 `extractNativeLibs=true` 且 `nativeLibraryDir` 下文件齐全
- [ ] 示例站点在窄屏/大字号下排版不溢出（当前内置样例带 `<!-- glassweb:builtin-sample v2 -->` 标记，
      应用启动时会自动把旧的未改动内置样例刷新为新版；用户自行编辑过的页面不会被覆盖）
