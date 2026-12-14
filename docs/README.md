# mini-nsh-zig 文档

第一次使用可以从[安装和计数器示例](../README.md)开始。应用项目中的命令使用已安装的 `nz`，仓库里的构建与验证命令从仓库根目录通过 `mise exec --` 执行。

## 开发应用

| 文档 | 适合查阅的内容 |
| --- | --- |
| [命令行与项目配置](CLI.md) | `nsh.json`、模块解析、编辑器配置、开发重载、Zig 扩展、字节码和签名 |
| [TSX 与响应式更新](TSX.md) | 编译范围、信号、生命周期、表单、列表、主题、文本编辑与 Markdown |
| [macOS 窗口与系统服务](MACOS.md) | 窗口和菜单、宿主消息、权限、文件、存储、网络与音频 |
| [原生适配器与渲染](NATIVE.md) | Rust 模块、回调、AppKit 组件、Canvas、Metal 和 GPU 生命周期 |
| [嵌入 AppKit](EMBEDDING.md) | 用 `NSHAppView` 托管独立的 TSX 界面，处理焦点、重载和销毁 |

## 开发框架

- [构建、测试与性能跟踪](TESTING.md)介绍本地 CI、无窗口断言、离屏截图、事件回放和 `--trace` 字段。
- [路线图](ROADMAP.md)记录当前里程碑与验收标准。[待办事项](BACKLOG.md)按影响范围列出尚未解决的兼容性问题。
- [macOS 移植与验证](MACOS_PORTING.md)说明如何复现差异、选择回归范围、记录失败，以及如何复查 M5 结果。
- [TSX 编译器对比](TSX_COMPARISON.md)和[列表性能](LIST_PERFORMANCE.md)提供特定版本的实验数据、复现命令与测量边界。

## 判断一个项目能否迁移

| 问题 | 依据 | 仍需单独检查 |
| --- | --- | --- |
| 能找到导出的名字吗？ | [上游导入检查](UPSTREAM_IMPORTS.md) | 类型与调用参数 |
| 编译器接受这些调用吗？ | [公开 API 与类型声明对照](PUBLIC_CONTRACTS.md) | 运行结果、权限和错误路径 |
| 交互和事件顺序符合预期吗？ | [共享脚本回放](SHARED_PORTING.md)和 [Mac 专用脚本](MACOS_PORTING.md#m4-results) | 平台差异、真实输入与画面 |
| 真实应用可以完成哪些操作？ | [mymd、Sakura、LivLiv Studio 验证](MACOS_PARITY.md) | 目标机器、外部服务与分发条件 |
| 用户在屏幕上能看到什么？ | [双窗口人工验收](../tests/macos/interaction/README.md) | 未实际观察的项目保留为未验证 |

旧版英文实验日志保存在[历史记录](history/README.md)，便于按提交查找原始步骤、计时和失败现场。日常开发请使用上面的中文指南。
