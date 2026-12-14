# nz 命令行与项目配置

`nz` 是 mini-nsh-zig 的 macOS 命令行工具，内置 TSX 编译器、运行时、项目模板、类型声明和 Zig 扩展 SDK。构建完成后可以把可执行文件带出源码目录。旧脚本中指向 `zig-out/bin/mini-nsh-zig` 的路径要改成 `zig-out/bin/nz`。项目清单、导入名、应用数据和缓存位置不变。

## 安装与升级

预编译版面向 Apple Silicon，最低部署目标是 macOS 14.0，已在 27.0.1 上测试，使用本机临时签名。若机器上装过 IBM Netezza，先用 `type -a nz` 检查命令名冲突。

```sh
brew install davidxifeng/tap/nz
nz --version
brew test davidxifeng/tap/nz
```

升级时先运行 `brew update`，再运行 `brew upgrade davidxifeng/tap/nz`。卸载用 `brew uninstall nz`。也可以按[源码构建说明](../README.md)生成本地版本。

**只运行可信项目和兼容的字节码。** 项目命令可能执行 Zig 构建脚本和加载动态库，即使只是生成类型。`capabilities` 约束 JS 应用对宿主服务的调用，原生代码拥有宿主进程的权限。

## 从创建项目到打包

选择一个新的工作目录。下列命令不显示窗口。需要交互开发时，在项目里运行 `nz dev`。

```sh
nz init Counter --name Counter --id com.example.counter
cd Counter
nz check
nz run --headless --press Tap --expect-text 1
nz build --release
nz run .nsh/out/App.nshbc --headless --expect-text 0
nz package --target macos -o ../Counter.app
../Counter.app/Contents/MacOS/mini-nsh-app --headless --expect-text 0
```

最后两次启动分别从字节码和应用包读取程序。计数只存在组件内存里，因此新进程会从 0 开始。

| 命令 | 用途 | 常用选择 |
| --- | --- | --- |
| `init [目录]` | 创建 `App.tsx`、`nsh.json`、忽略规则和编辑器配置 | 默认模板 `ts` 保留已有用户文件。`--template zig` 还会创建 `native.zig`，任一源文件或清单冲突就停止 |
| `dev [入口]` | 刷新类型并监听依赖变化 | `--headless` 只执行一轮，离屏重载用 `--watch-editor` |
| `run [入口]` | 运行目录、源文件或 `.nshbc` | `--name`、`--window-size 960x640`、`--fps`、`--trace`、`--headless` |
| `types [入口]` | 仅刷新声明和编辑器文件 | 不调用 tsc |
| `check [入口]` | 刷新声明后执行 TypeScript 检查 | `--format json`、`--tsc PATH`，`--` 后的选项转交 tsc |
| `build [入口]` | 检查静态导入并写入 `.nsh/out/App.nshbc` | `-o DIR` 或 `-o FILE.nshbc`，只验导入用 `--check-imports` |
| `package [入口]` | 生成并签名 `.nsh/out/<name>.app` | `-o DIR` 或 `-o PATH.app`，目标应用必须尚不存在 |

`run`、`dev`、`build` 和 `package` 支持 `--target macos`。`check` 独立执行，启动、重载、构建和打包都不会自动跑 tsc。要让类型错误阻止出包，使用 `nz check && nz package`。

### 从源码验证 Zig 模板

若已按[构建指南](TESTING.md)准备好本地工具链，可在本仓库根目录创建一个临时项目。下例始终使用这次构建的 CLI，避免误用 PATH 中的另一个版本。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
app="$PWD/zig-out/bin/nz"
work=$(mktemp -d)
mise exec -- "$app" init "$work/Counter" --template zig
mise exec -- "$app" check "$work/Counter"
mise exec -- "$app" run "$work/Counter" --headless --press Tap --expect-text 1
mise exec -- "$app" build "$work/Counter" --release
mise exec -- "$app" run "$work/Counter/.nsh/out/App.nshbc" --headless --expect-text 0
mise exec -- "$app" package "$work/Counter" -o "$work/Counter.app"
mise exec -- "$work/Counter.app/Contents/MacOS/mini-nsh-app" --headless --expect-text 0
```

## 入口、依赖与资源

默认使用当前目录下的 `App.tsx`。也可以在 `nsh.json` 里指定相对于项目根目录的入口。以下示例需要把入口放到 `src/Main.tsx`。

```json
{
  "name": "Notes",
  "id": "com.example.notes",
  "version": "1.0.0",
  "build": 1,
  "entry": "src/Main.tsx"
}
```

- 清单入口必须是相对路径，且不能包含 `..` 路径段。直接传入嵌套入口时，若向上找到的第一份清单明确指定了这个文件，就以清单所在目录为项目根，解析权限、`locales/` 和 `.nsh/`。
- `appInfo()` 读取 `id`、`name`、`version` 和 `build`，缺失字段为 `null`。源码运行和普通构建默认 `development: true`，`--release` 设为 `false`。字节码保留构建时的值。
- 静态相对导入和再导出依次尝试 `.tsx`、`.ts`、`.js` 及相应目录的 `index` 文件。可显式写扩展名。编译器支持本地包，尚未实现通用 npm 解析或动态分包。
- 本地依赖在主清单的 `dependencies` 中声明 `path`，包自己的 `nsh.json` 用 `"exports": {"kit/views": "tsx/views.tsx"}` 指定入口。只打包实际引用的导出。相对导入同一文件会共享模块状态。
- 引用项目以外的包时，为每个包传一次 `--dependency-root DIR`，`types`、`check`、`dev` 和构建命令应保持一致。相对路径和符号链接受授权目录约束。这里的授权只用于构建期读源码。
- JSON 用默认导入。图片导入含 `url`、以点为单位的 `size` 和可选的 `scales`。音视频和显式 `?url` 返回 `asset:/` URL。归档按 URL 保存一份资源，可用 `fetch` 发起 GET 或 HEAD，读取切片只复制请求的字节。

<a id="project-types"></a>

## 类型检查与编辑器

`nz init`、`nz types`、`nz dev` 和 `nz check` 都会准备 `.nsh/`，建议将它加入 `.gitignore`。`.nsh/types/nsh/` 包含公开模块、JSX、全局声明和扩展生成的 `native.d.ts`。`.nsh/tsconfig.json` 配置严格 JSX 推断和模块映射，默认不引入 DOM 和 Node 全局类型。

已有 `tsconfig.json` 会保留。需要接入默认配置时，合并下面的 `extends`，检查已有的 `paths`、`files` 和 `include` 是否覆盖生成配置。缺少入口的纯 TypeScript 目录也能执行 `check`。

```json
{
  "extends": "./.nsh/tsconfig.json",
  "include": ["**/*.ts", "**/*.tsx"]
}
```

首次检查会按架构下载 TypeScript 7.0.2，通过 SHA-512 校验后放入 `~/Library/Caches/mini-nsh-zig`。指定 `MINI_NSH_CACHE` 时使用该目录下的 `.mini-nsh-zig`。离线环境可设 `NSH_TSC` 或传 `--tsc /path/to/tsc`。增量信息默认写入 `.nsh/tsc.tsbuildinfo`，显式设置优先。

```sh
nz check --format json -- --skipLibCheck false
```

标准输出为版本 1 的 JSON，含 `ok`、项目根目录、错误和警告计数及诊断。文件路径相对于项目根，行列从 1 开始。检查失败时退出码非零。上游 `nsh/test` 驱动仍有[缺口](BACKLOG.md)，迁移时分别检查应用源码和完整测试项目。

## 编辑和排错

`nz dev` 使用本机文件监听器，监视入口、传递依赖和资源。替换的虚拟机完成链接、求值并准备好首个非空挂载批次后才接管界面。重载成功会重置组件状态。编译或挂载失败时旧界面仍在，修复后保存即可重试。已发生的存储写入和外部副作用无法回滚。

| 现象 | 优先检查 |
| --- | --- |
| `UnsupportedModule` | 核对包的 `exports` 和 `--dependency-root`。只有 TSX 子路径能导入时，检查根模块是否由原生库提供 |
| 找不到或重复导出 | `nz build --check-imports` 检查具名导入、再导出、歧义和循环。模块解析失败会阻断后续检查 |
| 类型检查通过但启动报错 | `nz --tsx App.tsx --dump-js` 查看入口降级结果。动态属性和回调仍需[运行测试](TESTING.md) |
| 报错位置在生成代码里 | 源码模式会把 QuickJS 栈映射回 TSX。生成包装代码的位置可能是近似值，发布归档只保留 QuickJS 位置 |
| 修改原生依赖后界面没变化 | 查看终端中的构建错误。首次添加扩展或修改监听集以外的文件时重启 `dev` |

<a id="zig-extensions"></a>

## Zig 扩展

安装 Zig 0.17.1 和 macOS SDK 后，执行 `nz init NativeCounter --template zig`。`mixed` 是同一模板的别名。清单会包含 `"zig": "native.zig"`。打开[生成的 Zig 入口](../src/cli/native.zig)可以看到下面的注册代码。

```zig
const nsh = @import("nsh");

comptime {
    nsh.module("app/native", struct {
        pub fn increment(value: f64) f64 {
            return value + 1;
        }
    });
}
```

[SDK](../src/cli/sdk.zig) 从公开函数生成模块和 TypeScript 声明。TSX 可以直接导入函数，例如将默认模板里的 `count.update(c => c + 1)` 改成 `count.update(increment)`。

```tsx
import { increment } from "app/native";
import { mount, Text } from "nsh";

mount(() => <Text>{increment(41)}</Text>);
```

参数支持 `f64`、`bool`、`[]const u8`，返回值还支持 `void`。调用在引擎线程同步执行，传入的字符串仅在调用期间有效。耗时操作、原生类和 GPU 提供方可接入[完整 ABI](NATIVE.md)。

`zig` 字段接受一个值或数组，所有路径都要位于项目内。

| 配置值 | 处理方式 |
| --- | --- |
| `"ext/native.zig"` | 自动提供 `@import("nsh")`。开发使用 ReleaseSafe，发布使用 ReleaseFast |
| `"ext/mylib"` 或 `"."` | 在该目录运行 Zig 项目构建，传入目标、优化模式和独立安装前缀。在 `lib/` 安装一份动态库，见[示例](../tests/native/zig/build.zig) |
| `{"path":"ext/mylib","library":"libsample.dylib"}` | 从安装目录的 `lib/` 中选定具体文件 |
| `"ext/module.dylib"` | 加载预编译模块 |
| `{"path":"native-zig","kind":"bridge","library":"libsakura_native.dylib"}` | 通过 `NSH_ZIG_LIB` 向单独的适配器提供一份 C ABI 桥接库，仍需注册适配器 |

例如，预编译适配器提供模块描述和类型，桥接库提供它调用的本地实现。两者都放在项目内部。

```json
{
  "name": "Bridge",
  "id": "com.example.bridge",
  "zig": [
    "ext/nsh-zig.dylib",
    { "path": "ext/libsakura_native.dylib", "kind": "bridge" }
  ]
}
```

编译器由 `NSH_ZIG` 或 PATH 上的 `zig` 提供。只导入 `nsh`、`std`、`builtin` 的独立单文件可按内容复用编译结果。其他导入、嵌入文件和目录项目交给 Zig 检查依赖图。`--trace` 会显示单文件的构建和缓存命中情况。

`dev` 启动时记录已有的 Zig、ZON、C、Objective-C 和头文件，跳过隐藏目录、`node_modules` 和 `zig-out`。原生修改先在隔离目录构建并检查导入。失败时旧应用继续运行，成功后关闭引擎和原生上下文，以原命令替换进程，内存状态重置。

<a id="livliv"></a>

## 在 LivLiv Studio 加载 Rust 适配器

在 LivLiv Studio `fe8fed4`，`livliv-nsh-native/stage` 和 `livliv-nsh-native/views` 来自 TSX，根导入 `livliv-nsh-native` 由 Rust 提供。`nz 0.1.0` 不会自动构建 Cargo 依赖。只用原清单会在 `src/avatar/state.ts:15:9` 遇到 `UnsupportedModule`。

假设仓库并排放置，从 mini-nsh-zig 根目录运行。下例使用应用需要的 `camera` 特性，保留原清单。

```sh
lib=$(mise exec -- python3 scripts/build_native.py ../livliv-nsh/ext/livliv-nsh-native --features camera)
mise exec -- nz run ../livliv-nsh --native "$lib" --headless
```

若希望在应用目录直接运行 `nz run`，可以在本地副本把库复制到 `.nsh/livliv-nsh-native.dylib`，再在清单顶层加入 `"zig": ".nsh/livliv-nsh-native.dylib"`。保留 `dependencies`，本次运行省去 `--native`。该文件通常被 Git 忽略，换机器、清理缓存或修改 Rust 源码和特性后要重新生成、复制并重启。

Homebrew `nz 0.1.0` 与 nsh-core 0.8.1 的两种启动检查均通过，初始挂载 2,393 项。摄像头采集和屏幕呈现另测。三款应用的其他依赖见[应用验证](MACOS_PARITY.md)。

<a id="shipping-the-result"></a>

## 字节码与 macOS 应用包

[归档实现](../src/js/project.zig)限制代码总量为 16 MiB，包含资源的完整归档最多 512 MiB。底层命令 `nz --compile App.tsx -o App.nshbc` 只打包入口可达的静态模块与资源。

**移动字节码时**，将 `App.nshbc` 与同级 `.nsh-libs/` 一起复制。`nz run` 会先核对归档记录的 BLAKE3 摘要再加载配套的库。摘要只能检测文件是否配套，无法证明来源。底层 `--bytecode` 和嵌入式 VM 需要自行注册原生代码。Zig 的 NSHB 和上游 NSHC 格式独立。

**生成应用包时**，`package` 暂存当前可执行文件、字节码、URL 方案、文档类型、语言资源、通知声音和必要的动态库，先签库再签应用，执行 `codesign --verify --deep --strict` 后发布到新路径。已安装的 CLI 可独立打包，无需 Python 和框架源码。测发布性能请用 ReleaseFast 构建的 CLI，`--release` 只影响应用元数据和原生扩展编译。

- 用 `--name`、`--id`、`--app-version`、`--build` 覆盖元数据。测试包建议用独立 ID。`--development` 保留开发标志，`--sign` 选择本地签名身份，`--microphone` 提供麦克风用途说明，`--app-window` 配置[独立子引擎](MACOS.md#host-messages)。
- 默认按主机架构和基线 CPU 构建，目标 macOS 14.0。可在清单设置 `{"macos":{"infoPlist":{"LSMinimumSystemVersion":"15.1"}}}`。目录型 Zig 项目需接收标准目标选项，并为显式目标提供 SDK 搜索路径，见 [build.zig](../build.zig)。
- 打包器核对启动器和动态库的 Mach-O 架构切片，以最高系统要求写入 `Info.plist` 并提示版本变化。显式最低版本低于 14.0 或低于任一二进制要求时构建失败。要兼容更早的系统，需要重新编译要求过高的库并在目标系统实测。
- 旧的 [Python 打包脚本](../scripts/package_macos.py)用于[开发包回归](MACOS_PARITY.md#development-bundles)，默认给标识符追加 `.mini-nsh-dev`。`nz package` 默认使用清单原 ID。

## 维护 Homebrew 发布包

先按[源码构建说明](../README.md)准备 Cargo 缓存。在 Apple Silicon Mac 上还需 Python 3.11+，部分依赖声明会从固定的上游地址下载并核对 SHA-256。

```sh
mise exec -- python3 scripts/homebrew.py
(cd dist && shasum -a 256 -c nz-*.tar.gz.sha256)
```

脚本在干净目录重建、核对部署信息和本地签名、执行无窗口 Counter 测试并收集依赖声明。它只写本地产物。发布时取 [build.zig.zon](../build.zig.zon) 的版本加 `v` 前缀创建标签，附上压缩包和校验文件。核实发布文件后，把 `dist/nz.rb` 放到 [Homebrew tap](https://github.com/davidxifeng/homebrew-tap) 的 `Formula/nz.rb` 并运行 `brew test davidxifeng/tap/nz`。
