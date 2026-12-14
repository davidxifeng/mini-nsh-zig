# mini-nsh-zig

mini-nsh-zig 是用 Zig 编写的原生 UI 框架，以 [Native Shell](https://github.com/longbridge/nsh) 为兼容目标。你用 TSX 描述界面，QuickJS-NG 运行应用逻辑，AppKit 负责 macOS 窗口和控件。

用命令行工具 `nz` 创建、调试和打包独立应用，或通过 [NSHAppView](docs/EMBEDDING.md) 把界面嵌入已有的 AppKit 项目。项目仍使用 `nsh.json` 和 `import … from "nsh"`。`nz` 与上游的 `nsh` 命令可以共存。

## 跑通第一个应用

在 Apple Silicon Mac 上，用 Homebrew 安装预编译版。纯 TSX 项目无需安装 Zig 或 Rust。首次执行 `nz check` 会下载固定版本的 TypeScript，也可以[指定本地编译器](docs/CLI.md#project-types)。

```sh
brew install davidxifeng/tap/nz
nz --version
nz init Counter
cd Counter
nz check
nz run --headless --expect-text 0 --press Tap --expect-text 1
```

最后一行会在无窗口模式下检查初始值、点击 `Tap`，再检查计数。看到 `steps=3 passed` 就说明三步都成功了。

## 让每次点击加 2

生成的 `App.tsx` 用 `signal` 保存计数。下面省略了样式，保留了完整的点击逻辑。

```tsx
import { mount, signal, Text, View } from "nsh";

function Counter() {
  const count = signal(0);
  return <View>
    <Text>{count()}</Text>
    <View role="button" onPress={() => count.update(c => c + 1)}>
      <Text>Tap</Text>
    </View>
  </View>;
}

mount(Counter);
```

组件在挂载时执行一次。点击按钮更新信号后，读取 `count()` 的文本随之变化。

运行 `nz dev` 打开开发窗口。在 `App.tsx` 里把 `c => c + 1` 改成 `c => c + 2` 并保存。重载成功后计数从 0 开始，再点一次会显示 2。如果编译失败，窗口会显示错误并保留上一次成功的界面。修正后再次保存即可。

## 生成应用包

停止开发进程后，在 `Counter` 目录执行。`package` 直接从项目生成应用，请选择尚不存在的输出路径。

```sh
nz check && nz package -o ../Counter.app
```

`Counter.app` 默认使用本机临时签名（ad hoc）。预编译的 `nz` 目标系统为 macOS 14.0，已在 macOS 27.0.1 上验证。最低部署版本只描述构建目标。Developer ID 签名、公证和跨机器分发仍待验证。

只需要字节码时运行 `nz build --release`。产物是 `.nsh/out/App.nshbc`。有原生扩展时，移动归档要带上同级的 `.nsh-libs/`。仅对可信项目执行这些命令，生成类型也可能运行原生构建脚本。

## 从源码构建

在仓库根目录使用 mise、Zig 0.17.1、Rust/Cargo 和 macOS SDK。QuickJS-NG 随仓库提供。构建在离线模式下调用 Cargo，新环境先下载锁定的依赖。

```sh
mise exec -- cargo fetch --locked --manifest-path vendor/taffy_ffi/Cargo.toml
mise exec -- zig build
mise exec -- zig-out/bin/nz run examples/Counter.tsx --headless \
  --press "Increment (+1)" --expect-text "Count: 1"
mise exec -- zig build test
```

仓库的 [Counter](examples/Counter.tsx) 比 `nz init` 模板多了主题、输入框和重置按钮。再看 [Tasks](examples/Tasks.tsx) 学习列表更新，或用 [Showcase](examples/Showcase.tsx) 试试一万行虚拟列表、图片和浮层。

## 继续阅读

| 想做什么 | 从这里开始 |
| --- | --- |
| 配置入口、检查类型、热重载或打包 | [命令行与项目配置](docs/CLI.md) |
| 写组件、管理状态和处理长列表 | [TSX 与响应式更新](docs/TSX.md) |
| 打开第二个窗口、读写文件或访问网络 | [macOS 窗口与系统服务](docs/MACOS.md) |
| 调用 Zig 函数或接入已有的原生库 | [Zig 扩展](docs/CLI.md#zig-extensions) · [原生适配器与渲染](docs/NATIVE.md) |
| 跑测试、截取离屏画面或排查慢帧 | [构建、测试与性能跟踪](docs/TESTING.md) |
| 评估现有 Native Shell 项目的迁移成本 | [三款应用的验证记录](docs/MACOS_PARITY.md) · [兼容性与已知差异](docs/PUBLIC_CONTRACTS.md) |

[文档目录](docs/README.md) · [开发路线图](docs/ROADMAP.md) · [待办事项](docs/BACKLOG.md)

当前处于 **M5 macOS 发布验证**。M0 至 M4.1 和首期 CLI 验收已完成。实际输入法候选窗、VoiceOver 朗读、物理手势和屏幕呈现时间仍待实测。iOS 与 Web 后端暂缓。
