> 开发过程记录：文中出现的绝对路径为开发机上的工作目录，仓库内对应文件已整理到本目录或 tools/。

# notes-mariadb：MariaDB 第二批（jniLibs + 安装脚本 + 数据包）

日期：2026-12-25 执行：夜半（dsh）。**未改动 `glassweb/` 任何文件。**

## 0. 结论

- MariaDB 13.1.2（Termux aarch64）**不带任何插件即可运行**：`mariadb-install-db` 建库成功、`mariadbd`
  启动成功、socket/TCP 登录与建库成功（InnoDB 内建；`ha_*.so` 附加插件不需要）。
- 发现引擎一个**真机也会触发的 bug**：install-db 预置的 `root@127.0.0.1` 是空密码，引擎用
  `CREATE USER IF NOT EXISTS 'root'@'127.0.0.1' IDENTIFIED BY ...` 不会改已有用户密码，
  导致 `127.0.0.1` TCP 登录 1045。必须加 `ALTER USER 'root'@'127.0.0.1' IDENTIFIED BY ...`
  （详见 §5，需改 `RootfsManager.initDatabaseIfNeeded` 的 SQL）。
- proot 下 bionic 对主线程栈边界的探测返回错误值，MariaDB 会报 `Thread stack overrun`（4–64 GB）。
  **这是 proot 环境问题**（原生 Termux 正常）；为完成本机冒烟，测试配置临时加了
  `thread_stack=64G` + `thread_handling=no-threads`。引擎的 my.cnf 不应带这两项；真机需实测确认（见 §6）。

## 1. 产物路径

| 路径 | 内容 |
| --- | --- |
| `mariadb-staging/lib/arm64-v8a/` | 原始 staging（13 个文件，版本化 soname 尚未改名） |
| `jnilibs-mariadb/lib/arm64-v8a/` | **最终 jniLibs**（经 `glassweb/tools/prepare_jnilibs.py` 规范化，closure OK） |
| `staging-data/mariadb-data/bin/mariadb-install-db` | 改写后的安装脚本（755） |
| `staging-data/mariadb-data/share/mariadb/**` | MariaDB 数据文件（沿用第一批） |
| `dist-data/` | v1.0.1：`mariadb-data-13.1.2-2.tar.gz`、`nginx-data-1.31.11.tar.gz`、`manifest.json`、`manifest.local.json` |
| `scripts/build_mariadb_jnilibs.py` | 收集可执行 + DT_NEEDED 闭包到原始 staging |
| `scripts/prepare_mariadb_script.py` | 下载后改写 `mariadb-install-db` |
| `scripts/mariadb-smoke-test.sh` | proot 端到端冒烟（含 §5/§6 修正） |
| `licenses/` | 各 Termux 包版权文件（第一批已收集；mariadb 也在内） |
| `build/termux-packages.json` | 42 个包的版本/来源 URL/sha256 |

## 2. jniLibs 清单（`jnilibs-mariadb/lib/arm64-v8a/`，13 个）

原始名 → 规范化名（规范化只改文件名与 ELF `.dynstr` 里的 soname 字符串，脚本 `prepare_jnilibs.py`）：

| 最终文件名 | 来源（Termux 包:bin） | 用途 |
| --- | --- | --- |
| `libmariadbd.so` | mariadb:bin/mariadbd | 服务器 |
| `libmariadb.so` | mariadb:bin/mariadb | 客户端（经 tools/mariadb 符号链接调用） |
| `libmy_print_defaults.so` | mariadb:bin/my_print_defaults | install-db/启动配置解析 |
| `libresolveip.so` | mariadb:bin/resolveip | install-db 主机名检查 |
| `libandroid-support.so` | libandroid-support | 依赖 |
| `libc++_shared.so` | libc++ | 依赖 |
| `libcrypt.so` | libcrypt | 依赖 |
| `libcrypto_4.so` | openssl:libcrypto.so.4 | TLS 依赖 |
| `libedit.so` | libedit | 客户端行编辑 |
| `libncursesw_6.so` | ncurses:libncursesw.so.6 | 客户端终端 |
| `libpcre2-8.so` | pcre2 | 依赖 |
| `libssl_4.so` | openssl:libssl.so.4 | TLS 依赖 |
| `libz_1.so` | zlib:libz.so.1 | 依赖 |

说明：`prepare_jnilibs.py` 输出 `patched .dynstr in 29 elfs`（含与第一批合并测试时），`dependency closure OK`。
单独对这 13 个跑 `build_mariadb_jnilibs.py` 时闭包为 13 文件、无未解析 NEEDED。
没有 `libaio`/`liburing` 依赖；InnoDB 通过 `innodb_use_native_aio=0` 工作（引擎 my.cnf 已有）。

## 3. 安装脚本

`mariadb-install-db`（21746 字节，mode 755）放入 `mariadb-data` 组件 `bin/`，由引擎用
`tools/sh` 执行。改写内容（见 `scripts/prepare_mariadb_script.py`，全部从 Termux 原脚本机械替换）：

1. shebang：`#!/data/data/com.termux/files/usr/bin/sh` → `#!/bin/sh`。
2. 默认 `ldata` 改为 `${PREFIX:-.}/var/lib/mysql`。
3. `my_print_defaults` 查找分支：
   `$dirname0//data/data/com.termux/files/usr/bin/my_print_defaults` → `$dirname0/my_print_defaults`；
   兜底 `print_defaults` 改为 `${PREFIX:-.}/bin/my_print_defaults`（引擎会在 rootfs/bin 建链接）。
4. `--basedir` 分支：`mysqld="$basedir//data/data/com.termux/files/usr/bin/mariadbd"`
   → `mysqld="$basedir/bin/mariadbd"`（引擎在 rootfs/bin 建 `mariadbd` 链接，已由 RuntimeLinks 覆盖）。
5. 其它无 basedir 兜底分支里的 `/data/data/com.termux/files/usr` 全部改为 `${PREFIX:-.}` / `$basedir`。
6. 改写后脚本内 `/data/data/com.termux/files/usr` 出现次数为 0（脚本构建时校验）。

实际执行仍建议始终传 `--basedir=<rootfs>`（引擎已传），`$basedir/bin` 下的
`my_print_defaults`、`mariadbd`、`resolveip`、`mariadb` 符号链接由引擎的
`RuntimeLinks.ROOTFS_BIN_LINKS` 创建，已覆盖脚本需要的名字。

**busybox applet**：实测脚本用到的命令全部在 `RuntimeLinks.BUSYBOX_APPLETS` 现有列表内
（sh/sed/awk/grep/cat/ls/rm/mkdir/mv/cp/chmod/chown/basename/dirname/head/tail/tr/date/test/printf/
expr/find 等），**无需增删**。

## 4. 插件结论

- `plugin-dir` 指向 nativeLibraryDir 或 rootfs/lib/mysql/plugin 都可以；本测试指向 nativeLibraryDir，
  启动日志只出现 `Plugin 'FEEDBACK' is disabled`（内建禁用，不是错误）。
- `ha_*.so` 等 Termux 插件没有放进 jniLibs（它们不带 `lib` 前缀，且当前不需要）。
- 启动、建库、InnoDB 建表/写入都正常，说明**最小可用集合不需要插件**。
- 若将来要 InnoDB 之外的引擎/认证插件，需实测 `lib<name>.so` 改名后 MariaDB 能否加载，或
  `plugin-load-add=<full path>`。**未验证**。

## 5. 端到端冒烟（proot，已通过）

`sh scripts/mariadb-smoke-test.sh`（把 `jnilibs-staging` + `mariadb-staging` 合并后用
`prepare_jnilibs.py` 生成测试用 nativelib，模拟引擎的 tools/、rootfs/bin 链接与工具名）：

```
== 1. mariadb-install-db via tools/sh ==
install-db OK (aria_log... ibdata1 ... mysql performance_schema sys undo001..)
== 2. start mariadbd (nativeLibraryDir path directly) ==
mariadbd up
== 3. set root password + create app db (tools/mariadb) ==
password + app db OK
== 4. stop and restart mariadbd ==
== 5. connect over TCP with root+password and query ==
version	datadir	plugin_dir
13.1.2-MariaDB	/tmp/glassweb-db-e2e/data/mysql/	/tmp/glassweb-db-e2e/nativelib/
Database
app
information_schema
mysql
performance_schema
sys
RESULT: PASS
```

覆盖：install-db（经 BusyBox sh）、mariadbd 直接以 `<nativeLibraryDir>/libmariadbd.so` 启动、
socket 连接、设密码建 app 库、停止重启、以 root@127.0.0.1 + 密码 TCP 连接并查询。
`--user=root` 仅因本机 proot 以 root 运行而加（真机 app uid 不需要，引擎也没有）。

**实测发现的引擎 SQL bug（需修 `RootfsManager.initDatabaseIfNeeded`）**：
- Termux 的 `mysql_system_tables_data.sql` 已预置 `root@127.0.0.1`（空密码）和 `root@::1`。
- 现有 SQL 只 `ALTER USER 'root'@'localhost'`，再 `CREATE USER IF NOT EXISTS 'root'@'127.0.0.1'
  IDENTIFIED BY ...`：因用户已存在，密码保持为空 → 之后 TCP 用密码登录报
  `ERROR 1045 (28000): Access denied for user 'root'@'127.0.0.1'`。
- 修复：在 `CREATE USER IF NOT EXISTS` 之后补
  `ALTER USER 'root'@'127.0.0.1' IDENTIFIED BY '$password';`
  （冒烟测试已按此验证，TCP 登录成功）。如要支持 IPv6 本机，同理处理 `'root'@'::1'`。
- 其余 SQL（GRANT、建 `app` 库）与随后连接均正常。

## 6. proot 特有现象：Thread stack overrun（需真机复核）

现象：在 proot 中直接运行 Termux 的 MariaDB，`install-db` 或 `mariadbd` 启动时报
`Thread stack overrun: <4G–64G> bytes used of a 299008 byte stack`；`--thread-stack=64G` 能过检查，
但每连接线程会按该值申请栈导致 `pthread_create failed ... Out of memory`。

根因：`THD::set_thread_stack()` 调用 `my_get_stack_bounds()`；Linux 分支走
`pthread_getattr_np()/pthread_attr_getstack()`，bionic 对主线程通过 `__find_main_stack_limits` +
`getrlimit` 计算栈基址；在 proot 下该值明显异常（Maps 有 `[stack]`，但差值呈 4–64 GB 随机值）。
原生 Termux 无此问题，属 proot 环境限制，而非二进制缺陷（已对照 bionic/MariaDB 源码确认调用链）。

为验证功能流程，`mariadb-smoke-test.sh` 只在测试用配置 `data/conf/my.proot.cnf` 里追加：
```
thread_stack = 64G
thread_handling = no-threads
```
**这两项不要写进引擎生成的 my.cnf**；真机请用原配置验证（预计正常，但本机无法复现真机，标记为「未验证」）。

## 7. 数据包（v1.0.1）

- `dist-data/mariadb-data-13.1.2-2.tar.gz`（1.46 MB）：`share/mariadb/**` + `bin/mariadb-install-db`。
- `dist-data/nginx-data-1.31.11.tar.gz`（沿用第一批）。
- `manifest.json`：`version=1.0.1`、`arch=arm64-v8a`、criticalFiles 仍为数据文件
  （`share/nginx/mime.types`、`share/nginx/fastcgi_params`、`share/mariadb/english/errmsg.sys`、
  `share/mariadb/charsets/Index.xml`、`share/mariadb/mariadb_system_tables.sql`）。
- `manifest.local.json`：URL 为 `http://127.0.0.1:18080/<filename>`。
- 两份 manifest 的 sha256/size 已与文件复核一致；tar 内确认有 `bin/mariadb-install-db` 与 critical 数据。
- 组件版本升为 `13.1.2-2`（Termux 包版本），文件名随之变化，避免同名不同内容缓存问题。

## 8. 验证矩阵

| 项 | 方式 | 结果 |
| --- | --- | --- |
| jniLibs 13 文件、规范化改名、closure | `prepare_jnilibs.py` | 通过（dependency closure OK） |
| `mariadb-install-db` 经 tools/sh 执行 | proot 冒烟 | 通过（建库成功） |
| `mariadbd` 以 nativeLibraryDir 路径直接启动 | proot 冒烟 | 通过（需 §6 测试绕过） |
| 设 root 密码（localhost + 127.0.0.1）建 app 库 | proot 冒烟 | 通过（需 §5 SQL 修正） |
| 重启后 TCP 127.0.0.1 root+密码查询 | proot 冒烟 | 通过 |
| 无插件启动/运行 | 冒烟日志 | 通过（仅 FEEDBACK 内建禁用） |
| 真机（非 proot）启动、无 thread_stack 绕过 | — | **未验证（需装新 APK 实测）** |
| MariaDB 附加插件（ha_*.so）加载 | — | **未验证（当前不需要）** |
| 16 KB page 对齐 | — | **未验证** |

## 9. 给 Claude 的改动清单

1. `RootfsManager.initDatabaseIfNeeded` 的 SQL：补
   `ALTER USER 'root'@'127.0.0.1' IDENTIFIED BY '$password';`（必须，否则 TCP 登录 1045）。
2. 把 `jnilibs-mariadb/lib/arm64-v8a/` 的 13 个文件并入项目 jniLibs（与第一批重复的
   `libandroid-support.so`、`libc++_shared.so`、`libpcre2-8.so` 覆盖即可）。
3. 新 APK 装真机后先试默认 my.cnf（不要带 thread_stack/no-threads）：若仍出现
   `Thread stack overrun`，请把该设备 `getprop ro.build.version.sdk`、日志发我，再评估是否需要
   engine 侧 workaround；目前判断是 proot 独有。
4. 其它引擎代码（tools 链接、rootfs/bin 链接、my.cnf plugin-dir、shellCommand）已与我的测试对齐，无需改。
