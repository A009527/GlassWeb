# 代码优化记录（2026-12-26）

在不改变功能行为的前提下，对 Flutter 端与 Kotlin 引擎的热点路径做了一轮通读与优化。
版本：`1.0.4+5`。

## 优化项

| 位置 | 原问题 | 优化 |
| --- | --- | --- |
| `lib/features/files/presentation/syntax_highlighter.dart` | 编辑器每次输入都重新编译一个很大的高亮正则 | 按语言缓存编译后的 `RegExp`（语言集合固定且很少） |
| `lib/core/format.dart` `previewLine` | 截断时可能把代理对（emoji）切成半个字符 | 截断点落在高代理项时回退一位，保持文本完整 |
| `lib/features/dashboard/application/services_controller.dart` | 排序比较器里反复调用 `List.indexOf` | 启动时预计算 id → 序号映射 |
| `RootfsManager.statusMap()` | 状态轮询时重复读取/解析安装元数据，并再次调用 `isInstalled()` | 元数据只读一次并复用，`isInstalled` 抽出可传入已解析元数据的私有版本 |
| `RootfsManager.sha256Of()` | 每个字节执行一次 `"%02x".format()` | 查表转十六进制，减少大文件校验的分配与调用 |
| `LogBus.appendToFile()` | 每条日志都调用 `mkdirs()` 并新建 `File` 对象 | 缓存每个服务的日志 `File`，目录只在缺失时创建 |
| `ProcUtils.pidOf()` | 每次启动/停止都做反射查找并创建 `Regex` | `Method` 与正则转为静态懒加载缓存，兜底逻辑不变 |
| `FtpServer.listLine()` / `MDTM` | 每个文件 / 每次命令都 new `SimpleDateFormat` | 用 `ThreadLocal<SimpleDateFormat>` 按会话线程复用 |
| `SettingsStore` | 三个校验用的 `Regex` 在方法内每次重建 | 提升为伴生对象常量 |
| `ServerEnginePlugin.updateSettings()` | 每次更新设置都重建两个 key 集合，`runningCount()` 调两次 | 集合提到 companion 常量；实时状态只读一次 |

## 测试（本次优化后）

- `flutter analyze`：**No issues found**
- `flutter test`：**33 项全部通过**（原 27 项 + 新增 6 项）
  - 新增 `test/syntax_highlighter_test.dart`：3 项（语言识别、高亮不改文本、缓存后重复调用一致）
  - 新增 `test/models_test.dart` 中 `previewLine` 组：3 项（短行原样、截断加省略号、不切分代理对）
- Kotlin 单测 `./gradlew :app:testDebugUnitTest`：**21 项全部通过**，0 失败
- `flutter build apk --debug`：构建成功；裁剪/16KB 对齐/签名通过
  （`dist/GlassWeb-debug-arm64-stripped.apk`，约 107 MB，versionName 1.0.4）

## 说明

- 以上改动不改变页面、接口或配置行为；`previewLine` 的代理对处理属于既有的“不切断 emoji”语义修正。
- 构建/真机运行行为仍需在设备上验证；本次只做了静态分析与单测、构建校验。
