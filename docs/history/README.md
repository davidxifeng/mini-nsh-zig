# 实验日志存档

这里保存 2026-12-15 文档整理前的三份英文长篇记录，便于复核历史结论中的版本、提交、计时、失败现场与实验条件。正文沿用当时的措辞和命令，旧版路径、命令名和未完成事项可能已经变化。日常操作以[中文文档目录](../README.md)中的指南为准。

| 当前指南 | 历史记录 | 可直接查阅的部分 |
| --- | --- | --- |
| [移植与验证](../MACOS_PORTING.md) | [M0 到 M5 完整日志](MACOS_PORTING.md) | [原始基线](MACOS_PORTING.md#baseline) · [M4.1 性能](MACOS_PORTING.md#m41-final-regression-and-cost) · [CLI 成本](MACOS_PORTING.md#cli-costs) · [构建哈希](MACOS_PORTING.md#clean-local-builds) |
| [应用验证](../MACOS_PARITY.md) | [应用与原生行为日志](MACOS_PARITY.md) | [输入与文件](MACOS_PARITY.md#macos-inputs-and-file-transfers) · [编辑器](MACOS_PARITY.md#multiline-editing-and-synchronized-scrolling) · [GPU](MACOS_PARITY.md#gpu-frame-comparisons) · [写入安全](MACOS_PARITY.md#mymd-data-safety) |
| [共享用例回放](../SHARED_PORTING.md) | [共享组件移植日志](SHARED_PORTING.md) | [旧版本计数](SHARED_PORTING.md#entry-measurements) · [参考版本变化](SHARED_PORTING.md#reviewed-reference-changes) · [回归范围](SHARED_PORTING.md#shared-gate-and-further-public-checks) |

查阅更早的 README 或工程清单时，可从本仓库的历史提交读取。例如 `git show b07db9a:README.md` 和 `git show b07db9a:docs/ROADMAP.md`。
