# 构建与测试

在仓库根目录通过 `mise exec --` 运行构建、单元测试和 CI。

```sh
mise exec -- zig build
mise exec -- zig build test
mise exec -- scripts/ci.sh
```

其他构建目标和参数也沿用这个前缀，例如 `mise exec -- zig build types`。需要运行上游兼容性用例时，使用 `NSH_ROOT=../native-shell mise exec -- scripts/ci.sh`。

本地 `.mise.local.toml` 将 `.git/zig-cache` 放到 PATH 前面，让构建命令和 CI 子进程共用项目的托管缓存。使用 `mise exec -- which zig` 检查实际入口，使用 `mise exec -- zig-cache doctor .` 只读检查缓存路径和构建路由。缓存管理说明见 `~/github/utils/zig-cache/README.md`。
