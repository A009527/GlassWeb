> 开发过程记录：文中出现的绝对路径为开发机上的工作目录，仓库内对应文件已整理到本目录或 tools/。

# notes-optionA：Termux 包 → jniLibs staging + 数据型 rootfs

日期：2026-12-25  执行：夜半（dsh）  **未改动 `glassweb/` 任何文件**。

## 1. 产物路径

| 路径 | 内容 |
| --- | --- |
| `jnilibs-staging/lib/arm64-v8a/` | 40 个 ELF：4 个可执行（改名 `lib*.so`）+ 36 个依赖库，114 MB |
| `jnilibs-staging/MANIFEST.txt` | 每个文件：来源包:相对路径 + sha256 |
| `jnilibs-staging/BUILD-INFO.json` | 同上结构化数据 |
| `jnilibs-staging/RESIDUAL-TERMUX-PATHS.txt` | 仍含 `/data/data/com.termux` 字面量的文件清单 |
| `dist-data/` | 数据型 rootfs：`nginx-data-1.31.11.tar.gz`、`mariadb-data-13.1.2.tar.gz`、`manifest.json`、`manifest.local.json` |
| `design-optionA.md` | 分层、jniLibs 命名契约、引擎接口约定、验证矩阵 |
| `scripts/` | `fetch_termux.py`（下载/解包/依赖解析）、`build_jnilibs.py`（平铺 staging + patchelf）、`verify_staging.py`、`smoke-test.sh`、`serve_range.py` |
| `build/termux-raw/` | 解包后的原始 Termux 文件树（缓存，可删） |
| `licenses/` | 从 deb 的 `share/doc/*/copyright` 收集的版权文件 + `SUMMARY.tsv` |
| `staging-data/` | 数据组件打包前的目录 |

## 2. 来源 / 版本 / 许可证

全部来自 [Termux 官方主仓库](https://packages.termux.dev/apt/termux-main/dists/stable/main/binary-aarch64/)（aarch64），
版本与 sha256 记录在 `build/termux-packages.json`（42 个包）。主要组件：

| 组件 | 版本 | 上游 | 许可证（上游项目） |
| --- | --- | --- | --- |
| nginx | 1.31.11-1 | nginx.org | BSD-2-Clause |
| php / php-fpm | 8.5.14 | php.net | PHP License 3.01 |
| busybox | 1.38.0-1 | busybox.net | GPL-2.0 |
| mariadb（数据已取，二进制第二批） | 2:13.1.2-2 | mariadb.org | GPL-2.0（客户端库部分 LGPL-2.1） |
| openssl / openssl3 | 1:4.1.1 / 3.6.5 | openssl.org | Apache-2.0 |
| pcre2 | 10.50 | pcre2project | BSD-3-Clause |
| zlib | 1.4 | zlib.net | zlib |
| libxml2 | 2.15.4-1 | GNOME | MIT |
| libicu | 79.1 | unicode-org | Unicode/ICU License |
| libc++ | 30 | LLVM | Apache-2.0 with LLVM exception |
| libcurl | 8.24.0-1 | curl.se | curl license |
| 其它（libsqlite、libpng 等） | 见 json | — | 以 `licenses/*.copyright` 和上游为准 |

说明：Termux 索引本身不带 License 字段；`licenses/` 是从 deb 内 `share/doc/*/copyright` 收集的，
部分包未随包提供该文件。许可证列按上游常见许可证人工标注，**不是法律审计**；对外分发前请以
各包 copyright / 上游 LICENSE 为准。GPL 组件（busybox、mariadb 等）再分发应附许可证与源码获取方式。
**未使用 KSWEB 的二进制或资源**（仅参考其目录结构，未复制进产物）。

## 3. 构建流程（可复现）

```sh
cd /root/workspace/rootfs-prep
python3 scripts/fetch_termux.py                    # 默认 nginx php-fpm busybox；已含 mariadb 数据包
python3 scripts/build_jnilibs.py                   # 收集可执行 + DT_NEEDED 闭包，patchelf rpath=$ORIGIN
python3 scripts/verify_staging.py                  # 静态校验
sh scripts/smoke-test.sh                           # 实跑冒烟
```

`build_jnilibs.py` 当前把 4 个可执行都放进 staging（`libnginx.so`、`libphp-fpm.so`、`libphp.so`、
`libbusybox.so` + `libbusybox.so.1.38.0`）。若想省 APK 体积，可去掉 `libphp.so`（约 24 MB）——
改 `EXECUTABLES` 即可；`libphp-fpm.so` 与它同源同大小，必须保留。

`build_jnilibs.py` 的做法：
1. 索引 `build/termux-raw/*/data/data/com.termux/files/usr/lib/**/*.so*`（含符号链接解析）；
2. 从可执行文件的 `DT_NEEDED` 广度优先收集依赖（跳过 `libc.so`/`libm.so`/`libdl.so` 等 bionic 系统库）；
3. 平铺复制到 `lib/arm64-v8a/`，`chmod 755`，`patchelf --set-rpath '$ORIGIN'`；
4. 记录来源与 sha256，并统计残留 `/data/data/com.termux` 字面量。

## 4. 验证方式与结果

### 4.1 静态校验（已跑，通过）
`python3 scripts/verify_staging.py`：
- 40 个文件，全部 aarch64 ELF；4 个可执行 interpreter 均为 `/system/bin/linker64`、权限 `0755`；
- 所有 `DT_NEEDED` 都能在目录内或 bionic 系统库中找到；无 `libpthread.so.0`/`ld-linux` 等 glibc 标记；
- 所有文件的 RPATH 都是 `$ORIGIN`。

### 4.2 实跑（Android `/system/bin/linker64`，本机 proot，已通过）
`sh scripts/smoke-test.sh` 关键结果：
```
== busybox sh ==
busybox-sh-ok
aarch64
== nginx -v / -t ==
nginx version: nginx/1.31.11
nginx: the configuration file .../nginx.conf syntax is ok
nginx: configuration file .../nginx.conf test is successful
== php-fpm -v / -t ==
... NOTICE: configuration file .../php-fpm.conf test is successful
== start php-fpm + nginx and curl ==
HTTP: hello from php-fpm mysqli=yes
```
- 冒烟配置与 `ConfigGenerator` 的 nginx/php-fpm 配置同形，端口换成 18080/19000。
- `php -m` 确认内建 `mysqli`、`mysqlnd`、`pdo_mysql`、`openssl`、`curl`、`mbstring`、`intl`、`zip` 等。
- 额外实测：`nginx -e <file> -t ...` 消除了编译期默认 error_log 的 `[alert]` 告警（退出码 0）。

### 4.3 数据包（已通过）
- `make_rootfs.py` 生成 2 个组件包 + manifest，`sha256`/`size` 与文件一致（用 Python 重新计算结果 OK）。
- 解包后 5 个 criticalFiles 全部存在。
- `scripts/serve_range.py`：`Range: bytes=0-99` 返回 `206 Partial Content`、`Content-Range: bytes 0-99/1521635`、长度 100。

### 4.4 环境相关的测试细节（不是问题，但要知道）
- 本机 proot 以 root 运行，所以 `php-fpm` 需要 `-R`（allow-to-run-as-root）；**真机上 app 以自身 uid 运行，不需要 `-R`，也不要加**。
- `php-fpm -v` 仍会打印一次 `Unable to create opcache lock file in /data/data/com.termux/files/usr/tmp`：
  因为 `-v` 在读取 php.ini 前就初始化了 opcache。`-t` 和实际启动（读取带 `opcache.lockfile_path` 的 php.ini 后）正常。
  这条不代表启动失败。
- `/system/bin/linker64` 在本机会提示找不到 `/linkerconfig/ld.config.txt`，纯告警，不影响运行。

## 5. 已知未验证项

1. **真机行为**：APK 安装后 `nativeLibraryDir` 解压出的 `lib*.so` 是否可执行、`filesDir/tools/sh`
   符号链接指向 nativeLibraryDir 是否通过 SELinux 的 exec 检查——均需装包实测（本机只有 proot）。
2. **DT_RUNPATH 单独生效**：测试时一直显式设了 `LD_LIBRARY_PATH`；`$ORIGIN` RUNPATH 单独加载未单独验证（引擎本来就会设 LD_LIBRARY_PATH）。
3. **MariaDB（第二批）**：`mariadbd`/`mariadb`/`mariadb-install-db`、插件加载、初始化全流程、脚本里的
   Termux 硬编码路径（`design-optionA.md §1.4`）都还没做/没测。数据文件已打包。
4. **动态 PHP 扩展**：当前不需要（mysqli 静态内建）；未来若加，`lib<ext>.so` + `extension=...` 的方案未验证。
5. **16 KB page 设备**：当前设备 4K 页；未检查 ELF 的 16 KB 段对齐。
6. **64 位 Android 上 Termux 包的运行库假设**：我们只带 40 个文件的闭包；`resolv_conf` 等
   运行期配置文件（如 `/etc/resolv.conf` 替代）未打包，若 PHP 需要 DNS 解析（curl）需再确认。
   目前演示站点不涉及外网解析。

## 6. 本地镜像源

```sh
cd /root/workspace/rootfs-prep
python3 scripts/serve_range.py --dir dist-data --port 18080
# 另开：curl -s http://127.0.0.1:18080/manifest.local.json
# 断点续传测试：curl -r 0-99 http://127.0.0.1:18080/mariadb-data-13.1.2.tar.gz -o /tmp/x
```
`manifest.local.json` 与 `manifest.json` 仅 URL 不同（前者 `http://127.0.0.1:18080/<filename>`），
可直接替换 engines 的 mirror base URL 做端到端下载测试。真实部署时请把 `dist-data/` 全量上传到
`manifest.json` 中 base-url 对应的目录。

## 7. 给 Claude 的源码改动清单（按优先级）

1. `RuntimeEnv.build`：`nativeLibraryDir` 进 `PATH`/`LD_LIBRARY_PATH` 且 library 路径放最前；
   `binaryOf` 解析 `lib<n>.so` 优先、`rootfs/bin` 回退。
2. `ConfigGenerator.phpIni`：加 `opcache.lockfile_path = "<tmpDir>"`（**必须**）；`extension_dir` 指向 nativeLibraryDir。
3. `ProcessManager`：nginx 参数加 `-e <logs>/nginx-error.log`。
4. 初始化逻辑：创建 `<filesDir>/tools/` 符号链接（至少 `sh` → `libbusybox.so`），并用于执行脚本。
5. MariaDB（第二批）：rootfs/bin 符号链接、脚本 shebang/硬编码路径改写、插件目录对齐——细节见 `design-optionA.md §1.4`。
