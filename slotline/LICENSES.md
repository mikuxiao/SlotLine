# 开源软件许可声明（Third-Party Licenses）

本项目采用 **MIT License** 开源（见仓库根目录 `LICENSE`）；所有直接与传递依赖均严格选用宽松开源许可（MIT / BSD-2-Clause / BSD-3-Clause / Apache-2.0），**不包含任何 GPL / AGPL / LGPL 或商业受限授权依赖**，可自由合规分发。

## 直接依赖清单（对齐 `pubspec.yaml`）

| 包名 | 版本 | 许可证 | 用途 |
|---|---|---|---|
| `flutter` (SDK) | 3.x | BSD-3-Clause | 跨平台 UI 框架 |
| `calendar_view` | 2.0.0 | MIT | 日视图分页、滚动与事件布局承载 |
| `flutter_slidable` | 4.0.3 | MIT | 时段卡片右滑快捷完成交互 |
| `table_calendar` | 3.1.3 | Apache-2.0 | 「更多」面板可收起迷你月历 |
| `motor` | 1.1.0 | MIT | 基于物理弹簧与 Cupertino/Material Motion 的交互式 1:1 过渡动效引擎 |
| `flutter_animate` | 4.5.2 | BSD-3-Clause | 悬浮叠层卡片入场与微交互动画编排 |
| `flutter_riverpod` | 2.6.1 | MIT | 状态管理 |
| `drift` | 2.35.4 | MIT | 本地 SQLite ORM |
| `sqlite3` | 3.9.1 | MIT | SQLite 绑定与原生库构建钩子 |
| `shared_preferences` | 2.5.6 | BSD-3-Clause | 轻量偏好设置持久化 |
| `path_provider` | 2.1.6 | BSD-3-Clause | 应用私有目录路径 |
| `uuid` | 4.6.0 | MIT | 事件唯一标识符生成 |
| `intl` | 0.19.0 | BSD-3-Clause | 日期与时间格式化 |
| `archive` | 4.8.3 | MIT | `.slotline.zip` 完整备份容器流式编解码 |
| `crypto` | 3.0.8 | BSD-3-Clause | 备份清单 SHA-256 完整性校验与附件内容寻址 |
| `cryptography` | 2.9.0 | Apache-2.0 | `.slbak.enc` 端到端加密（AES-256-GCM + PBKDF2-HMAC-SHA256） |
| `cupertino_icons` | 1.0.9 | MIT | 图标资源 |
| `flutter_lints` (dev) | 6.0.0 | BSD-3-Clause | 静态代码检查规则 |
| `build_runner` (dev) | 2.17.1 | BSD-3-Clause | 代码生成驱动 |
| `drift_dev` (dev) | 2.35.3 | MIT | Drift 编译期代码生成 |
| `androidx.work:work-runtime-ktx` (Android) | 2.10.0 | Apache-2.0 | Android 系统级后台定时备份调度与网络约束（WorkManager） |

## 应用内查看方式
用户可在应用内 **设置 → 关于 → 开源许可** 中随时查看 Flutter 框架与全部依赖包的完整开源许可正文。
