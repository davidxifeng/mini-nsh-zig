# 构建与测试

在仓库根目录通过 `mise exec --` 运行构建、单元测试和 CI。

```sh
mise exec -- zig build
mise exec -- zig build test
mise exec -- scripts/ci.sh
```

其他构建目标和参数也沿用这个前缀，例如 `mise exec -- zig build types`。需要运行上游兼容性用例时，使用 `NSH_ROOT=../native-shell mise exec -- scripts/ci.sh`。

本地 `.mise.local.toml` 将 `.git/zig-cache` 放到 PATH 前面，让构建命令和 CI 子进程共用项目的托管缓存。使用 `mise exec -- which zig` 检查实际入口，使用 `mise exec -- zig-cache doctor .` 只读检查缓存路径和构建路由。缓存管理说明见 `~/github/utils/zig-cache/README.md`。

# macOS 移植

- 按 [路线图](docs/ROADMAP.md) 中当前指派的里程碑推进。验收口径、参考版本和回归方法见 [移植与验证](docs/MACOS_PORTING.md)。暂缓 iOS 和 Web 后端。
- 先用原始用例复现，查阅对应 nsh 实现，确认状态归属、事件顺序、线程和性能策略，再在 Zig 侧修复。区分导入、类型、行为、原生呈现与性能结果。
- 自动 UI 测试使用 headless 或离屏模式。窗口不得显示、激活或抢占焦点。使用临时数据和隔离的系统服务。原版应用与临时补丁分开验收。
- 每完成一个独立功能，验证受影响的用例并单独提交。阶段结束时记录版本、复现命令、通过项、失败原因和未验证项。
