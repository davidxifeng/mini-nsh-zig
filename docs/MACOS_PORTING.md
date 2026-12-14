# macOS 移植与验证

[路线图](ROADMAP.md)决定当前里程碑。本页说明如何比较行为、哪些结果可以复用，以及 M5 还缺什么。按应用复现请看[三款应用验证](MACOS_PARITY.md)，逐次修改、性能表和失败现场见[英文原始记录](history/MACOS_PORTING.md)。

<a id="m5-initial-qualification"></a>

## M5 目前验证到哪里

截至 2026-12-15，第一台测试机为 Mac15,3，arm64，macOS 27.0.1（26A434），SDK 27，Zig 0.17.1。框架对照源码为 Native Shell `d9266d3fc`。日常 CI 使用隐藏窗口。下表的前台结果来自另行安排的专用测试窗口。

| 项目 | 已观察到的结果 | 还不能确认的事项 |
| --- | --- | --- |
| 部署 | 启动器和 Zig 扩展默认目标为 14.0。三个应用包的 plist 和九个 Mach-O 文件都记录 14.0，移动后通过本地签名检查 | 14、15 或 26 上的实际运行，另一台 Mac 的安装 |
| 输入和窗口 | Tab、标记文本、原生确认、窗口快捷键、辅助窗口开关和重启后计数通过 | 真实候选窗、选词、VoiceOver 朗读、全键盘访问 |
| 文档与菜单 | Launch Services 发现处理程序，冷启动和后续打开按序到达，菜单键盘选择、重新打开和取消退出通过 | Finder 的实际菜单、拖到 Dock、跨应用焦点和系统快捷键冲突 |
| 双视图嵌入 | 两种重载和关闭顺序、焦点交接、局部滚轮、缩放、旋转与并行动画通过 | 触控板实际手势、宿主拦截事件、物理屏幕呈现 |
| 富文本 | 选定工作负载下 Xcode Main Thread Checker 和 TSan 均无诊断 | 未插桩的 Rust 依赖、其他并发路径 |
| 发布 | 本地临时签名、迁移路径、离屏启动、框架两次干净构建通过 | Developer ID、公证、Gatekeeper 分发 |

<a id="deployment-and-desktop-follow-up"></a>

### 最低版本与实际运行

保留上游显示回调需要的 macOS 14.0 构建目标，建议优先在 26 和 27 上做交互测试。应用可[单独提高最低版本](CLI.md#shipping-the-result)。曾有两个位置直接引用仅在 macOS 26 提供的 `NSAccessibilityHeadingRole`，`738f661` 改为与上游一致的 `AXHeading` 名称，并把 Objective-C 的未保护可用性诊断视为构建错误。动态选择器和第三方库仍需实机检查。

历史 CI 结果按可执行文件版本区分。`0c5e465` 的上游 CI 通过 438 项兼容性运行、252 个上游脚本及 9 组完整应用。随后 `738f661` 分别通过 218 项 Zig 测试、双加载方式的辅助功能检查、嵌入和三个应用包检查。该轮未在 `738f661` 重跑完整 CI。详见[原始记录](history/MACOS_PORTING.md#three-application-development-trials)。

<a id="active-window-checks"></a>

### 组合输入与显示

程序设置标记文本后，第一次确认应结束组合，下一次确认只提交一次。自动化覆盖 [InputComposition](../tests/compat/InputComposition.tsx) 和 [InputConfirm](../tests/compat/InputConfirm.tsx)。前台拼音试验中，应用和同窗的原生 `NSTextField` 都只收到字面值 `nihao`，探测退出码为 77，**真实输入法组合仍未验证**。

120 Hz 屏幕上曾记录 12 次显示回调和 16 次 Core Animation 完成回调。多个挂载可共享一次显示回调。不能据此推断掉帧或实际呈现时间。观察候选窗、VoiceOver 和实机手势需按[交互清单](../tests/macos/interaction/README.md)单独安排。

<a id="appkit-host-embedding"></a>

### 两种多窗口测试

[NSH Interaction](../tests/macos/interaction/README.md) 在一个引擎里运行两个窗口，移动到含 Unicode 的目录后执行 29 步，重启再执行 3 步，只有累计次数持久化。[AppKit 宿主](EMBEDDING.md)则在同一宿主中创建两个独立引擎。键盘在右侧时，左侧仍能接收指针手势。停止左侧引擎后右侧快捷键仍可用。[嵌入原始数据](history/MACOS_PORTING.md#appkit-host-embedding)包含两种销毁顺序和内存记录。

<a id="clean-local-builds"></a>

### 干净构建与性能

在 `62580e3` 使用 Cargo 和 rustc 1.100.1，两个空目录各重新构建 191 个 Cargo 目标。Rust 静态库、CLI、宿主动态库和头文件逐字节一致。脚本通过路径重映射消除生成源码里的随机构建目录，使用独立缓存。哈希对照仅覆盖框架。四个原生适配器和应用包的构建条件见[干净构建明细](history/MACOS_PORTING.md#clean-local-builds)。

同机离屏首次挂载对比使用同一批归档和适配器，每组预热后交替运行 11 对新进程，第二组交换初始次序。下表是 `3ef7027` 与 `b800663` 的中位数，单位为毫秒。内存来自新版另 5 次启动的峰值中位数。

| 应用 | 初始挂载项 | 第一组 | 交换次序后 | 峰值 MiB |
| --- | ---: | ---: | ---: | ---: |
| Sakura | 1,514 | 43.05 → 43.53 | 43.12 → 43.26 | 98.22 |
| LivLiv Studio | 2,393 | 41.11 → 39.06 | 37.37 → 37.31 | 174.73 |
| StoatMD | 296 | 22.21 → 21.98 | 20.79 → 20.73 | 90.17 |

后续 `b800663` 与 `101af22` 的短样本在交换顺序后出现相反趋势。该数据只能说明这几次 Zig 构建的表现。对照 Native Shell 和屏幕帧时间仍需独立测试。

<a id="verification-cadence"></a>

## 如何复验

先准备[构建环境](TESTING.md)。参考仓库放在 `../native-shell`，只读使用。当前对照版本为 `d9266d3fc286fed2facaf1702803fdcae1a6b7c9`，另行比较 SDK 时使用 `nsh 0.9.0 (24aaed6)`。记录实际提交，避免把输入变化算作实现进展。

```sh
git -C ../native-shell rev-parse HEAD
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
mise exec -- python3 scripts/upstream_imports.py --root ../native-shell --json .cache/upstream-imports.json
```

**2026-12-15 复验通过。** 在 macOS 27.0.1（26A434，arm64）和 Zig 0.17.1 上，以上游 `d9266d3fc` 为参考运行了 `NSH_ROOT=../native-shell mise exec -- scripts/ci.sh`。四份回放报告记录的仓库版本均为 `3220c5f`，可执行文件 SHA-256 前缀均为 `380a46aa2cf9`。CI 通过 438 项兼容性检查。27 个 Mac 专用脚本、225 个共享脚本和 9 组完整应用在两种加载方式下均通过，每种加载方式在隔离和完整应用模式下各执行 4,651 项断言。单元测试使用了构建缓存。此次未运行前台探测或三款应用的完整产品验收，应用源码检查另见[应用复查](MACOS_PARITY.md)。

已构建 CLI 后，可独立复跑两组 Mac 专用脚本。`--gallery` 使用每组原始应用入口，包含全部用例切换。共享用例的过滤、平台适配和负向对照见[共享回放](SHARED_PORTING.md)。

```sh
mkdir -p .cache
mise exec -- python3 scripts/macos_replay.py --json .cache/macos-replay.json
mise exec -- python3 scripts/macos_replay.py --gallery --json .cache/macos-gallery.json
mise exec -- python3 scripts/test_macos_replay.py --report .cache/macos-replay.json --gallery .cache/macos-gallery.json
```

M5 的额外检查需要 Xcode、已缓存的锁定 Cargo 源码和足够的本地构建空间。先构建默认库，再让 TSan 构建复用未插桩的 Rust 库。以下命令按检查项选用。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- zig build embed -Doptimize=ReleaseFast
mise exec -- python3 scripts/test_embed.py
mise exec -- python3 scripts/test_embed_bundle.py
mise exec -- python3 scripts/check_macos_text.py
mise exec -- zig build -Dtsan -Dstrip=true -Dskip-cargo=true -p .cache/m5/tsan
mise exec -- python3 scripts/check_macos_text.py --tsan --bin .cache/m5/tsan/bin/nz
RUSTUP_AUTO_INSTALL=0 RUSTUP_TOOLCHAIN=stable mise exec -- python3 scripts/check_macos_release.py --twice
```

[诊断记录](history/MACOS_PORTING.md#deployment-and-interaction)说明了 Zig 自带 TSan 对同步对照样本的误报，以及如何验证 Xcode 的运行库可以识别未同步写入。应用级检查另需[原生适配器和开发包](MACOS_PARITY.md#development-bundles)。

<a id="how-to-compare-behavior"></a>

## 从失败用例到修复

1. **复现原始输入。** 固定版本、清单、权限、语言、时间、窗口尺寸、数据和动作序列。先记录第一个失败步骤，再缩小用例。参考[上游兼容性约定](https://github.com/longbridge/nsh/blob/e6c09eac4f889563f846dc2f838abe999b7074f0/docs/dev/compatibility.md)。不要用 Zig 的输出反向生成预期。
2. **确认语义归属。** 从声明与注册顺着 `nsh-js`、`nsh-core`、`nsh-base`、`nsh-platform-macos` 查到实现。记录路径、符号、状态归属、事件顺序、线程、分配与释放策略。区分同步抛错与异步拒绝。
3. **做独立对照。** 同一原始应用在两端使用相同适配器和数据。两端同样失败时保留应用或共享依赖的证据。仅 Zig 失败时缩到框架或适配器。原版、临时补丁、应用仓库的正式修复分别验收。
4. **修改共享实现。** 在编译器、引擎或平台层解决对应问题，避免针对具体应用的分支。覆盖成功、拒绝、非法参数、清理，以及任务未完成时重载。临时改错一项预期，确认测试能在对应行失败。
5. **扩大回归。** 先跑最小用例，再按导入、`covers` 和实际依赖查关联用例。涉及共享状态时复跑整组应用，检查切换与资源释放。类型、权限、存储、编译器或挂载路径改变时复跑全部相关项目。每个独立改动验证后单独提交。

<a id="native-and-performance-checks"></a>

### 区分自动结果与实机观察

自动测试使用无窗口或不可激活的离屏窗口。启动、打开子窗口、重载和销毁全程不抢焦点。临时主目录、私有剪贴板、回环服务和合成事件均要写入记录。不得在自动测试中修改真实文件、登录项或系统快捷键，调用 Finder、摄像头和麦克风，或重启用户应用。

在明确授权的前台验证中，单独记录真实输入法、VoiceOver、Dock、Finder、菜单跟踪、全局快捷键、媒体和登录项表现。用相同的发布负载对比性能，区分预热与样本，交换运行顺序，分别报告延迟分布、峰值与保留内存、布局与挂载数量、实际显示帧。可复用[列表](LIST_PERFORMANCE.md)、[编辑器](../scripts/bench_editor.py)和[应用包](../scripts/bench_bundles.py)的测量脚本。

### 阶段报告怎么写

每行对应一个参考版本、用例 ID、运行模式和加载方式。记下源码与清单哈希、平台、工具链、适配器、命令、预期与实际值、首个失败行、已执行与总断言数及责任层。保留间歇性失败和未执行的步骤。

| 判定 | 要求 |
| --- | --- |
| 通过 | 所有适用步骤都执行且符合预期。源码与字节码分别报告，两者通过才算一条完整通过的用例 |
| 失败 | 观察到差异，指出框架、编译器、适配器、应用或原因未明 |
| 阻塞 | 依赖、链接、驱动、参考实现或环境阻止执行，注明未到达的断言 |
| 未测或排除 | 分别写明尚未执行或不适用的原因，保留原分母 |

<a id="m4-results"></a>

## M4 及 M4.1 的回归基线

M4 在 `cda4d84` 通过，参考源码为 `d9266d3fc`。下表是**每种加载方式**的独立计数，TSX 与删除临时源码后的 NSHB 都通过。断言是步骤的子集。完整应用模式增加了切换用例的步骤。

| 范围 | 适用 / 选中 | 隔离步骤 | 完整应用步骤 | 每种模式断言 |
| --- | ---: | ---: | ---: | ---: |
| macos、desktop | 27/27 | 281 | 308 | 201 |
| 7 组共享用例 | 225/229 | 5,474 | 5,699 | 4,450 |
| 合计 | 252/256 | 5,755 | 6,007 | 4,651 |

[导入检查](UPSTREAM_IMPORTS.md)的 256 项全部链接。共享组中有 4 项要求不同的平台身份，另有 14 项采用[已记录的桌面差异](SHARED_PORTING.md#acceptance-at-d9266d3fc)。每种加载方式另通过 23 个离屏原生步骤。6 个 Mac 和 24 个共享负向对照能发现故意写错的断言或不支持的操作。

<a id="m41-acceptance"></a>

**M4.1** 在 `1210b65` 通过 211 项 Zig 测试、严格类型检查和带上游的 CI。四份回放报告来自同一份 ReleaseFast 可执行文件。修复了首次绑定异常、Apple 回调撤销、原生任务取消和公开样式声明。[SDK 报告](PUBLIC_CONTRACTS.md)仍列出 88 项 macOS 组件属性差异，名称计数无法证明签名或行为完全相同。见[最终回归与耗时](history/MACOS_PORTING.md#m41-final-regression-and-cost)。

<a id="cli-phase-1-acceptance"></a>

**首期 CLI** 在 `a522367` 验证了项目命令、原生 Zig 构建和开发重启。原生预检失败时旧应用仍运行，修复源码后只重启一次。归档与配套库一起移动后可运行。见[CLI 验收与成本](history/MACOS_PORTING.md#cli-phase-1-acceptance)。

## 早期里程碑与版本切换

<a id="m0-results"></a>

- **M0** 在 `d11bf4c` 修复应用探针的归档权限预期，三款应用的 225 个源码文件通过语法检查。6 个隔离试点每种加载方式通过 43 项断言，错误预期和未知动作能被捕获。[原始基线](history/MACOS_PORTING.md#m0-results)

<a id="m1-results"></a>

- **M1** 在 `b4050bc` 对照 `e6c09eac4`，26 个 Mac 用例中 18 个通过，8 个链接阻塞。每种加载方式执行 100 项断言，另 96 项未到达。[步骤清单](history/MACOS_PORTING.md#m1-results)
- **M2** 分别记录 [mymd](history/MACOS_PORTING.md#m21-results)、[Sakura](history/MACOS_PORTING.md#m22-results) 和 [LivLiv Studio](history/MACOS_PORTING.md#m23-results) 的框架验收。应用层的保存、退出、重叠请求另见[应用修复记录](MACOS_PARITY.md)。

<a id="m3-results"></a>

- **M3** 在旧版 `e6c09eac4` 上让两组完整应用的 26 个用例全部通过。每种加载方式 298 步，含 196 项断言。M4 更换参考版本后新增 1 个 Mac 用例和 2 个共享用例，因此两期总数不同。[M3 原始数据](history/MACOS_PORTING.md#m3-results)
