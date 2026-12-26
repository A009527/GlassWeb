# GlassWeb 发布说明

> 版本：**1.0.4+5**（debug arm64 构建，约 107 MB，debug 签名）
> 发布日期：2026-12-26

## 一句话介绍

**GlassWeb 是一款 Android 本地 Web 服务器套件**——在手机上免 Root 运行
**Nginx / Apache + PHP-FPM + MariaDB + BusyBox**，用液态玻璃界面一键启停服务、
管理站点与文件、查看实时日志，并自带 Adminer 与 phpMyAdmin。

## 发布视频

- 文件：`GlassWeb-release-video.mp4`（1080×1920 竖屏，30fps，35 秒，H.264 + AAC，约 6.6 MB）
- 封面：`GlassWeb-release-poster.jpg`
- 发布位置：`DSH-Go/` 目录
- 制作方式：基于应用真实图标与功能清单制作的 Motion Graphics 宣传动效（非真机录屏）；
  配乐由本地程序合成（无第三方音乐素材）。生成脚本：`tools/make_release_video.py`。

视频章节：

| 时间 | 内容 |
| --- | --- |
| 00:00–00:04 | 品牌开场：应用图标、GlassWeb、本地 Web 服务器套件 |
| 00:04–00:10 | 一键部署：Nginx / Apache / PHP-FPM / MariaDB / FTP 服务卡片 |
| 00:10–00:16 | 完整开发栈：6 张技术卡片与特性 |
| 00:16–00:21 | 站点运营：网站、文件、终端与实时日志 |
| 00:21–00:27 | 数据库管理：Adminer、phpMyAdmin、MariaDB 连接信息 |
| 00:27–00:31 | 液态玻璃：轨道弧 + 应用图标 |
| 00:31–00:35 | 发布收尾：现已发布 |

## 功能亮点

- **完整运行时**：Nginx 1.31.11、Apache 2.4.72、PHP-FPM 8.5.14（mysqli / pdo_mysql 静态内建）、
  MariaDB 13.1.2（InnoDB 内建）、BusyBox 1.38、内置 FTP 服务器（默认端口 2121）。
- **免 Root、离线可用**：运行时二进制随 APK 以 `lib*.so` 形式发布，数据型 rootfs 内置在 APK 中，
  首次启动自动校验 sha256 并安装，全程无需联网；也支持从本地目录或网络镜像更新。
- **一键启停**：仪表盘展示运行数、CPU/内存；全部启动 / 全部停止 / 单独启停与重启。
- **多站点**：新增网站（名称、目录、端口、Nginx 或 Apache），保存后自动重生成配置并热重启。
- **文件与日志**：站点目录浏览/编辑/导入导出、语法高亮编辑；Nginx/PHP/MariaDB 实时日志与内置终端。
- **数据库工具**：随 APK 内置 Adminer 与 phpMyAdmin，复制到站点目录后开箱即用；支持查看/修改 root 密码。
- **辅助能力**：端口路由（Nginx 反向代理）、WebFace 导航页、局域网访问（二次确认）、保持唤醒、No-IP 动态域名。
- **界面**：液态玻璃设计、开屏动画、自适应图标、深浅色主题，遵循系统「减弱动态效果」。

## 安装与首次使用

1. 安装 APK：`GlassWeb-debug-arm64-1.0.4.apk`（或 DSH-Go 里的 1.0.4 版本）。
2. 首次启动：应用自动校验并安装内置数据 rootfs，随后进入仪表盘。
3. 点击「全部启动」，在浏览器访问 `http://127.0.0.1:8080`（Nginx）或 `:8081`（Apache）；
   示例页会尝试连接 MariaDB 并显示连接状态。
4. 设置页可查看 MariaDB root 密码、FTP 账号、Adminer / phpMyAdmin 入口。

## 已知限制

- 当前 APK 为 **debug 构建、debug 签名**，适合自用与内部测试；正式发布前建议换 release 签名并做真机回归。
- 真机上的服务端完整启动验证（SELinux 下 `files/tools` 符号链接执行、跨设备端口/ROM 差异）尚未逐项完成；
  本机（Android linker / proot）已验证 Nginx、PHP-FPM、MariaDB 的主要流程。
- 动态 PHP 扩展与 MariaDB 附加插件当前未验证（当前最小集合不需要）。
- 16 KB 页设备：jniLibs 静态对齐检查已通过（46/46），但尚未在 16 KB 页真机上实测。
- 视频为概念宣传动效，画面为示意界面，服务版本与功能描述以实际应用为准。

## 文件清单

| 文件 | 说明 |
| --- | --- |
| `GlassWeb-debug-arm64-1.0.4.apk` | 应用安装包（debug arm64，1.0.4+5） |
| `GlassWeb-release-video.mp4` | 发布视频（35 秒竖屏） |
| `GlassWeb-release-poster.jpg` | 视频封面 |
| `GlassWeb-发布说明.md` | 本说明 |
| `docs/optimizations.md` | 本轮代码优化与测试记录 |
| `tools/make_release_video.py` | 视频生成脚本（Pillow + numpy + ffmpeg，可重新出片） |

## 重新生成视频

```bash
cd /root/workspace/glassweb
python3 tools/make_release_video.py                 # 重新渲染完整 mp4
python3 tools/make_release_video.py --preview 2.2 7  # 导出单帧预览
```

## 第三方组件

运行时二进制来自 Termux 官方 aarch64 仓库（Nginx BSD-2-Clause、PHP License 3.01、MariaDB GPL-2.0、
Apache-2.0、BusyBox GPL-2.0 等），许可证与版权文件见 `docs/licenses/termux/`。

## 可直接复制的发布文案

```text
【GlassWeb 发布】把 Web 服务器装进口袋

在手机上免 Root 运行 Nginx / Apache + PHP-FPM + MariaDB，数据都在自己设备上。
· 一键启停 5 个服务
· 多站点 + 反向代理 + FTP
· 在线编辑文件、查看实时日志、内置终端
· 自带 Adminer 与 phpMyAdmin
· 液态玻璃界面，离线可用

35 秒发布视频：GlassWeb-release-video.mp4
安装包：GlassWeb-debug-arm64-1.0.4.apk（Android / arm64）
```

## 联系与反馈

使用中遇到问题或想提建议，请附上设备型号、Android 版本、复现步骤与应用日志；
发布视频与安装包均位于下载目录的 `DSH-Go/` 下。
