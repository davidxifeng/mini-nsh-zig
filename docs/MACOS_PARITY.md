# mymd、Sakura 与 LivLiv Studio 的 macOS 验证

迁移已有应用时，先确定入口缺少什么，再验证类型和关键操作。本页记录三个项目在指定版本上的证据。常规上游 CI 不会自动跑完这些应用。更细的事件顺序、文件内容、性能表和旧版本问题见[英文实验记录](history/MACOS_PARITY.md)。

## 先判断迁移成本

| 项目和参考版本 | 入口依赖 | 主要验收场景 |
| --- | --- | --- |
| mymd `8a6f431`，应用包名 StoatMD | `stoatmd/native`，设置窗口另配子引擎 | 笔记库、编辑、预览、冲突处理、保存、退出和重启 |
| Sakura `021759b` | `nsh-zig`、`sakura-native`、LivLiv 适配器、外部 TSX 包及 Zig 桥接库 | 会话和附件、流式取消、快速提问、托盘、语音客户端与头像 |
| LivLiv Studio `fe8fed4` | `livliv-nsh-native` 的 TSX 导出与 Rust 根模块 | 模型切换、相机、暂停、桌宠、GPU 资源回收和重载 |

### 2026-12-15 复查

使用本仓库 `3220c5f` 的 ReleaseFast CLI（SHA-256 前缀 `380a46aa2cf9`）、Zig 0.17.1、已有本地适配器和上表应用版本。语法检查逐文件生成 JS 并用 Node 复核。入口检查加载完整依赖图，导入检查核对具名绑定，类型检查只覆盖分离出的应用源码和声明。

| 应用 | 语法通过 | 入口编译 | 模块数 | 绑定错误 | 应用源码类型错误 / 警告 |
| --- | ---: | --- | ---: | ---: | ---: |
| mymd | 46/46 | 通过 | 86 | 0 | 0 / 0 |
| Sakura | 153/153 | 通过 | 168 | 0 | 0 / 0 |
| LivLiv Studio | 26/26 | 通过 | 53 | 0 | 0 / 0 |

本次 LivLiv 使用 `git archive fe8fed4` 的原版清单复查入口、导入和类型，并通过 `--native` 无窗口启动，初始挂载 2,393 项。另一次用本地清单的类型探测报 `FileNotFound`，原因和复现见下。以上检查未重跑三款应用的完整交互、外部服务和发布验证。

[M5 的另一次开发试验](history/MACOS_PORTING.md#three-application-development-trials)在临时副本登记预编译库，TSX 保持原样。应用源码诊断均降至零，但完整项目的测试部分在 Sakura、LivLiv、mymd 分别仍有 91、5、35 条诊断，涉及 `nsh/test`、上下文类型和测试数据。三款项目通过发布构建与一次错误编辑恢复。另一次上游 Sakura `nsh check` 在生成 Cargo 依赖描述时磁盘空间不足，完整原版流程仍未确认。

<a id="entry-compilation-and-runtime-imports"></a>

## 复现入口编译与导入

假设四个仓库并排放置。在 mini-nsh-zig 根目录准备[构建依赖](TESTING.md)、Python 3.11+、Node、Pillow 和可信的应用源码。先做不依赖原生适配器的语法检查。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mkdir -p .cache
mise exec -- python3 scripts/macos_apps.py --no-workflows --syntax --json .cache/apps-syntax.json
```

再按应用所用版本构建[原生适配器](NATIVE.md)。`bridge` 指 Rust 适配器，Sakura 的另一个 Zig 动态库在运行和打包时提供。不要把两者混用。以下完整入口命令假设清单保持仓库原样，未额外登记同一份库。

```sh
plugin=$(mise exec -- python3 scripts/build_native.py ../mymd)
bridge=$(mise exec -- python3 scripts/build_native.py ../sakura/ext/nsh-zig)
sakura=$(mise exec -- python3 scripts/build_native.py ../sakura/ext/sakura-native)
livliv=$(mise exec -- python3 scripts/build_native.py ../livliv-nsh/ext/livliv-nsh-native --features camera)

mise exec -- python3 scripts/macos_apps.py --no-workflows --entries --imports \
  --types "$plugin" "$bridge" "$sakura" "$livliv" \
  --dependency-root ../livliv-nsh/ext/livliv-nsh-native --json .cache/apps-entries.json
```

`--project` 可选 `mymd`、`sakura` 或 `livliv-nsh`。移除 `--no-workflows` 会增加隔离的组件和业务片段测试。`--apps DIR` 指向三个应用仓库的父目录。脚本收集各项结果后再决定退出状态。

<a id="type-compatibility"></a>

### LivLiv 类型检查报 FileNotFound

[本地启动配置](CLI.md#livliv)可将 `"zig": ".nsh/livliv-nsh-native.dylib"` 写进清单。[类型检查脚本](../scripts/app_types.py)会暂存清单、应用源码、主题、必要的包导出和生成的声明，但不会复制应用的 `.nsh/`。这样 `nz check` 会在临时目录找不到清单指向的库。保留本机设置，用已提交的原清单单独验证。

```sh
sample=$(mktemp -d)
mkdir "$sample/livliv-nsh"
git -C ../livliv-nsh archive fe8fed4 | tar -x -C "$sample/livliv-nsh"
mise exec -- python3 scripts/app_types.py "$plugin" "$bridge" "$sakura" "$livliv" \
  --project livliv-nsh --apps "$sample" --details
mise exec -- zig-out/bin/nz run "$sample/livliv-nsh" --native "$livliv" --headless
```

`UnsupportedModule` 则要先判断是 TSX 子路径还是 Rust 根模块未解析。`--dependency-root` 只授权读包源码，无法替代原生适配器。单独检查 Sakura 时，例如下面这样传入三个模块和外部包路径。

```sh
mise exec -- zig-out/bin/nz --native "$bridge" --native "$sakura" --native "$livliv" \
  --dependency-root ../livliv-nsh/ext/livliv-nsh-native --check-imports ../sakura/App.tsx
```

<a id="mymd-data-safety"></a>

## mymd 保存和退出

用普通用户运行，让只读目录确实能触发写入错误。各轮使用独立临时笔记库、存储和进程。`--case switch_failed`、`--case paired_settings`、`--case reload_source` 可缩小范围。安装了对应上游工具链时再执行最后一条参考运行。

```sh
mise exec -- python3 scripts/mymd_safety.py "$plugin" --json .cache/mymd-safety.json
mise exec -- python3 scripts/quit_save.py "$plugin"
mise exec -- python3 scripts/mymd_reference.py --json .cache/mymd-nsh.json
```

历史上 `aca9c9f` 的原始应用通过 22/52，临时保护补丁通过 52/52。应用正式修复 `c447c29` 和合并版 `8a6f431` 均重新通过 52/52。总数包含源码 18 次、独立归档 17 次、移动后的应用包 17 次。另一个应用测试套件在 `c447c29` 通过 131/132，滚动位置恢复用例单跑仍超时。见[修复后的复查](history/MACOS_PORTING.md#mymd-follow-up)。

- 在输入后 200 ms、自动保存的 700 ms 截止时间之前请求关闭或退出，再覆盖写入进行中又编辑、切换笔记和写入失败。对照磁盘字节、选中笔记、草稿与新进程恢复结果。
- 外部进程改变文件，检查干净重载和两种冲突选择。限制测试子进程的文件大小，在多字节文本中断暂存写入，核对原文件和临时文件清理。保留旧文件无法保证强杀或断电后找回未保存内容。
- 设置窗口使用独立引擎，核对偏好同步、隐藏重开、未决请求和监听器释放。写作模式见[富文本流程](history/MACOS_PARITY.md#writing-sessions)，滚动与折叠见[编辑器测量](history/MACOS_PARITY.md#editor-layout-and-fold-timing)。
- 上游无窗口 `quitRequest()` 只发通知。实际 macOS 默认退出动作、系统注销以及本地保存后四秒过滤窗口内的即时刷新仍需分别确认。

## Sakura 会话、桌面与模型

先准备 Sakura 对应版本的原生 Zig 库。路径不同时设置 `SAKURA_LIBRARY`，下文复用 `library`。以下脚本使用临时数据、私有桌面服务或本机回环。

```sh
library="${SAKURA_LIBRARY:-../sakura/native-zig/zig-out/lib/libsakura_native.dylib}"
mise exec -- python3 scripts/sakura_acceptance.py "$bridge" "$sakura" "$livliv" "$library"
mise exec -- python3 scripts/sakura_quit.py "$bridge" "$sakura" "$livliv"
mise exec -- python3 scripts/avatar_selection.py "$bridge" "$sakura" "$livliv"
mise exec -- python3 scripts/sakura_http.py "$bridge" "$sakura" "$livliv" "$library"
mise exec -- python3 scripts/sakura_ws.py "$sakura"
```

- `0bad07a` 的三个问题在上游精简用例也能复现。托盘没有请求进程退出，未完成的会话没有保存，较晚完成的旧模型覆盖了新选择。应用修复至 `ddbbf23` 后对应探测通过。[历史对照](history/MACOS_PORTING.md#sakura-follow-up)
- [会话检查](../scripts/conversations.py)独立读取 SQLite，检查附件字节、去重、全文搜索、中断标记和重启恢复。回环网关先推送部分文本，取消后核对断开和持久化。真实服务、录音和突然掉电仍需另测。
- [多窗口与托盘](history/MACOS_PARITY.md#macos-menu-bar-tray-and-application-lifecycle)分别检查快速提问、伴随窗口和退出。头像比较使用图像覆盖率、质心、姿态和渲染器释放，不能仅看选中项名称。

## LivLiv Studio 与 Metal

```sh
mise exec -- python3 scripts/gpu.py "$livliv" --studio ../livliv-nsh --output .cache/studio
mise exec -- python3 scripts/avatar_selection.py --framework "$livliv" --studio ../livliv-nsh
mise exec -- python3 scripts/studio_reload.py "$livliv" --studio ../livliv-nsh
```

在具备 Metal 的 Mac 上采集暂停和运行画面，检查相机、注视、拖动、桌宠与场景切换。每种加载方式连续替换模型 10 次，检查只保留一个图层且最终句柄全部释放。失败编辑应停在第 0 代，修复后切换到第 1 代并清除错误层。真实手势和模型特定形变另测。详见[GPU 原始数据](history/MACOS_PARITY.md#gpu-frame-comparisons)。

<a id="development-bundles"></a>

## 打包后更换目录复查

继续使用上面生成的四个适配器变量和 `library`。选用新目录，打包器会拒绝覆盖已有应用。此处使用 [`nz package`](CLI.md#shipping-the-result) 和本地临时签名。打包时添加麦克风用途说明，探测不会开始录音。

```sh
apps=$(mktemp -d)
mise exec -- zig-out/bin/nz package ../sakura/App.tsx -o "$apps/Sakura.app" \
  --native "$bridge" --native "$sakura" --native "$livliv" \
  --dependency-root ../livliv-nsh/ext/livliv-nsh-native --zig-lib "$library" \
  --microphone '用于语音对话'
mise exec -- zig-out/bin/nz package ../livliv-nsh/App.tsx -o "$apps/LivLiv Studio.app" --native "$livliv"
mise exec -- zig-out/bin/nz package ../mymd/App.tsx -o "$apps/StoatMD.app" --native "$plugin" \
  --app-window '{"module":"stoatmd/native","name":"SettingsWindow","channel":"settings","flag":"settingsWindow"}'
mise exec -- python3 scripts/test_bundles.py "$apps" --avatar-model ../livliv-nsh/assets/p01.livliv \
  --vrm-model ../livliv-nsh/assets/vrm/sendagaya_shino.vrm
mise exec -- python3 scripts/bench_bundles.py "$apps" --runs 5
```

[迁移脚本](../scripts/test_bundles.py)将副本移动到含 Unicode 的路径，重新检查签名，用临时主目录和数据目录直接启动离屏可执行文件。M5 历史记录中 Sakura 通过回环会话、头像和 VRM 测试，LivLiv 通过 34 步，StoatMD 通过 29 步并在重启后通过 11 步。签名检查不覆盖 Finder 启动、公证或跨机分发。

向上游 CI 额外传入 `MYMD_PLUGIN`、`NSH_ZIG_PLUGIN`、`SAKURA_PLUGIN`、`LIVLIV_PLUGIN` 和需要时的 `SAKURA_LIBRARY`，可加入这些应用的部分框架回归。完整产品验收仍需分别运行上面的流程。
