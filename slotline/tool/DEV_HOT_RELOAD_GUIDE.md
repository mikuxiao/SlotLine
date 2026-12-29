# 轻刻（SlotLine）Flutter Debug 热重载开发指南

本指南记录轻刻（`F:\work\schedule-dev\slotline`）的日常热重载约定，避免在开发调试阶段反复打包或重装 APK。

---

## 核心约定（已同步至 `E:\环境库\`）

- **日常开发一律走 Debug 热重载**：直接在纯 ASCII 路径 `F:\work\schedule-dev\slotline` 下以 Debug 模式运行在 Android 模拟器（`test36` / `test37`）或 USB 真机上；修改代码保存后使用 Flutter 自带 **Hot Reload**（`r` 或 VS Code 自动重载）立即刷新界面，**无需重新打包 APK，也不需要卸载重装**。
- **发版 / 长期装机再打 Release APK**：仅在需要导出正式安装包或长期安装到手机时，才运行 `slotline/tool/phone_build.sh`。

> 历史记录：2026-12-22 曾临时验证 Web / VS Code 左侧栏预览改造方案，随后按决策清理回滚（完整源码与配置副本保留在 `F:\work\schedule-dev\_backup\2026-12-22_flutter-hot-reload-vscode-cli\tools\`）。

---

## 常用启动方式

### 方式 1：VS Code 内 Debug + 保存自动热重载
1. 打开 `F:\work\schedule-dev` 或 `F:\work\schedule-dev\slotline`。
2. 确保 `test36` 模拟器或 USB 真机已在线，按 **`F5`** 启动 `SlotLine (Android Debug + Hot Reload)`。
3. 改代码停手 0.8 秒（或按 `Ctrl + S`），自动触发有状态 Hot Reload。

### 方式 2：CLI 一键拉起模拟器 + 极速热重载（无需打开 VS Code）
在 `F:\work\schedule-dev`（或直接双击根目录 `启动热重载.bat` / 按 VS Code 默认构建任务 `Ctrl + Shift + B`）执行：

```powershell
.\slotline\tool\dev.cmd run
```

**极速启动机制（Fast-Attach）**：
- 首次启动或修改了 `android/`、`pubspec.yaml` / `pubspec.lock` 时，会自动执行 `flutter run` 编译安装 Debug APK，并把原生层指纹缓存到 `.dart_tool/`；
- 之后只要仅修改了 `lib/*.dart`（或未改代码重启会话），再次启动会**自动跳过 Gradle 构建与 APK 重装**，直接并行拉起/复用已安装的 Debug App 并通过 `flutter attach` 秒连；若检测到关闭期间改过 Dart 代码，就绪后自动触发一次 `R`（热重启）同步最新代码；
- 如需手动强制走完整 Gradle 编译重装，附加 `-Rebuild` 即可。

常用参数与单键：
- 强制全量重编译重装：`.\slotline\tool\dev.cmd run -Rebuild`
- 指定 `test37` / 真机：`.\slotline\tool\dev.cmd run -Avd test37` 或 `-Device <设备ID>`
- 关闭模拟器置顶：`.\slotline\tool\dev.cmd run -NoPin`
- 单独启动并停靠模拟器：`.\slotline\tool\dev.cmd emu -Avd test36 -Dock`
- 查看设备列表：`.\slotline\tool\dev.cmd devices`
- 运行期间单键：`r` 热重载、`R` 热重启、`d` 断开调试（保留 App 运行，下次启动更快）、`b` 切换亮/暗主题、`q` 退出
