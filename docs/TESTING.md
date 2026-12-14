# 构建、测试与性能跟踪

本页命令从仓库根目录运行。自动 UI 测试只用无窗口或离屏模式，不显示窗口、不激活应用、不抢焦点。文件操作使用临时目录，网络使用本机回环，剪贴板、托盘和快捷键使用隔离实例。真实输入法、VoiceOver 和屏幕呈现的验证范围见[移植与验证](MACOS_PORTING.md)。

## 本地构建与 CI

准备 mise、Zig 0.17.1、Rust/Cargo 和 macOS SDK。构建会离线编译 [Rust 静态库](../vendor/taffy_ffi/Cargo.toml)，其中包含 Taffy、Markdown、语法着色和本地化等依赖。全新环境先填充 Cargo 缓存。测试脚本还使用 Python 3，部分应用和图像用例依赖 Pillow，部分语法检查需要 Node.js。

```sh
mise exec -- which zig
mise exec -- zig version
mise exec -- cargo fetch --locked --manifest-path vendor/taffy_ffi/Cargo.toml
mise exec -- zig build
mise exec -- zig build test --summary all
mise exec -- zig build smoke
```

`mise exec -- zig build` 输出 `zig-out/bin/nz`。开发机若配置了项目的 Zig 缓存包装器，`mise exec -- zig-cache doctor .` 可只读检查路由。发布测量使用 `mise exec -- zig build -Doptimize=ReleaseFast`，需要保留调试符号时加 `-Dstrip=false`。

从下列命令中按范围选择一条。带上游的 CI 已包含本地项目检查。[CI 脚本](../scripts/ci.sh)末尾执行 `git diff --exit-code`，已有未暂存的跟踪文件修改也会使该步失败。

```sh
mise exec -- scripts/ci.sh
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
```

CI 包含格式和语法、ReleaseFast 构建、单元测试、声明和 CLI、归档和应用包、嵌入宿主、离屏 AppKit、网络回环、资源回收和性能工作量断言。如检测到模拟器 SDK，还会检查 UIKit 原型编译。三款应用的独立验证需要[额外适配器](MACOS_PARITY.md)。

只跑兼容性时，先构建 ReleaseFast，再选本地或上游套件。单个上游用例的命令适合排错。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- scripts/compat.sh
NSH_ROOT=../native-shell mise exec -- scripts/compat.sh
mise exec -- python3 scripts/macos_replay.py --case desktop/window-open
mise exec -- python3 scripts/shared_replay.py --case base/base-nav-page --json .cache/nav.json
```

### 修改公开 API 后

[API 表](../src/js/api.zig)用于生成原生注册、标签识别和 [TypeScript 声明](../types/nsh.d.ts)。公共接口由[声明模板](../src/js/types.d.ts.in)补充。改表或模板后重新生成，检查差异，再验证正反类型用例。

```sh
mise exec -- zig build types
mise exec -- zig build check-types
mise exec -- zig build
mise exec -- zig-out/bin/nz check examples
mise exec -- zig-out/bin/nz check tests/compat --format json -- --skipLibCheck false
mise exec -- python3 scripts/check_contract.py
```

`mise exec -- zig build test` 也会逐字节核对已提交声明。设置 `MINI_NSH_TEST_INSTALL=1` 可额外检查空缓存中的并发安装和随后离线检查。

## 选择测试方式

| 模式 | 能观察到什么 | 适用命令 |
| --- | --- | --- |
| 无窗口 | 引擎同步处理事件，用 CoreText 测量，无 AppKit 窗口 | `--headless` |
| 离屏 AppKit | 隐藏且不可激活的面板、原生控件、命中测试、图层和像素 | `--smoke-test`、`--screenshot` 或要求原生视图的步骤 |
| 独立引擎线程 | 从启动线程到首个非空原生批次完成的时间 | `--await-first-mount 5000`，单独使用 |
| 开发重载 | 真实定时器和监听线程、旧树保留、修复后的新代次 | `--headless --watch --watch-editor`，见 [CI](../scripts/ci.sh) |

`--smoke-test` 和 `--screenshot` 即使与 `--headless` 同用，也会创建离屏 AppKit 面板。普通 `nz dev` 和单独的 `--watch` 会打开窗口。自动测试不要直接运行它们。

```sh
mise exec -- zig-out/bin/nz --headless --tsx examples/Counter.tsx \
  --expect-text "Count: 0" --press "Increment (+1)" --expect-text "Count: 1"
mise exec -- zig-out/bin/nz --tsx examples/Showcase.tsx --press "Open Overlay" \
  --expect-text "Close Overlay" --screenshot zig-out/overlay.png
```

步骤从左到右执行。目标缺失、歧义、被禁用或回调抛出未捕获错误时命令失败。出错时也可能生成错误界面的截图，请以退出状态为准。项目模板的按钮文本是 `Tap`，上例使用仓库里的 [Counter](../examples/Counter.tsx)。

### 根据断言选择操作

| 目的 | 示例步骤 | 判读方式 |
| --- | --- | --- |
| 文本与节点 | `--expect-text Ready`、`--expect-text-contains ead`、`--expect-absent Old`、`--expect-id save` | 文本默认精确匹配单个可见节点，子串不能为空 |
| 触发处理器 | `--press Save`、`--press-id save` | 直接派发给可用处理器，不模拟鼠标命中 |
| 原生命中 | `--expect-hit "stage 90 30"`、`--click-id save`、`--click "id:panel 20 15"` | 用隐藏视图命中测试，控件中心被遮挡时 `--click-id` 会失败 |
| 布局与样式 | `--expect-frame "a 4 2 139~1 28"`、`--expect-style "shade backgroundColor #2c2a2647"` | 几何为相对父节点的点数，`139~1` 表示允许 1 点误差 |
| 拖动与悬停 | `--touch "start 40 30 shift" --touch "move 240 80" --touch "end 240 80"`、`--hover "tip enter"` | 起点捕获目标，`cancel` 可中断。移动可合并，先前样本在 `event.coalesced` 中 |
| 列表与缩放 | `--scroll-id "feed 800"`、`--expect-offset "feed end"`、`--zoom-id "photo 2 50 25"` | 滚动用绝对偏移，`ancestor:note` 可定位最近的可滚动祖先 |
| 单行输入 | `--focus-id query --fill-id "query abc" --submit-id query --blur-id query` | 按 ID 分派应用事件，不向系统发按键 |
| 组合与选区 | `--editor 'ed {"select":[1,3],"insert":"你好","selection":[3,3]}'` | UTF-16 起止偏移。`mark`、`unmark` 模拟组合，不能验证输入法候选窗 |
| 编辑器补全 | `--editor 'query {"mark":"teng"}'` | `rows`、`active`、`choose`、`ghost` 看建议，`span`、`diagnostics`、`labels` 看着色和标注 |
| 键盘与焦点 | `--key 'id:panel mod+f'`、`--repeat-key mod+f`、`--expect-tab "first next last"` | 在选定窗口匹配快捷键或预测 Tab 目标 |
| 无障碍 | `--expect-accessibility 'pet {"role":"AXButton","selected":true}'`、`--adjust "label:Adjust sidebar width increment"` | 检查隐藏控件上的属性或原生动作，朗读需要单独观察 |
| 系统菜单 | `--show-menu-id note`、`--choose-menu '{"popup":true,"path":["Open"]}'` | 调用离屏菜单，测试驱动禁用系统响应链动作 |
| 桌面事件 | `--desktop-event '{"event":"reopen"}'`、`--expect-desktop '{"shortcuts":1}'` | 托盘和快捷键使用私有注册表 |
| 对话框 | `--await-alert '5000 Rename' --answer-alert '{"title":"Rename","action":"save","value":"Draft"}'` | 等待后回答队首请求，指定窗口可用 `id:side 5000 Rename` |
| 文件与粘贴 | `--pick-file samples/a.txt`、`--editor 'query {"paste":{"text":"hi"}}'` | 显式样本替代系统面板，未给选择样本时模拟取消 |
| 原生组件 | `--expect-native-props 'wifi {"name":"acme.toggle","props":{"checked":false}}'`、`--native-event 'wifi change {"checked":true}'` | 比较组件属性和事件，允许无适配器的绑定测试 |
| 环境变化 | `--system-scheme dark --system-locale ja_JP --reduce-motion on --screen-reader on` | 只改变测试环境，应用显式设置优先 |

更多参数组合见[兼容性脚本](../scripts/compat.sh)、[选择器](../tests/compat/Selectors.tsx)、[输入与粘贴](../tests/compat/InputPaste.tsx)和[辅助功能](../tests/compat/Accessibility.tsx)。

### 控制时间和外部服务

- 无窗口与离屏脚本的 `performance.now()` 从 0 开始，`Date.now()` 使用 2024 年 1 月 1 日 UTC 为起点。`--advance-ms 200` 依次处理截止时间和 Promise 任务，`--advance-ms 0` 处理零延时任务。
- `--await-native 3000` 最多等待三秒原生任务和 Promise 后续逻辑，虚拟时间不动。`--await-text "5000 Partial reply"` 可在流式请求尚未结束时等待文本，同时推进虚拟定时器。
- `--next-frame` 让列表从启动时就分帧填充预留行，每步推进脚本时钟 1/60 秒。`--expect-animated` 检查时间线表达式，`--expect-layer` 读取实际挂载图层。GPU 使用设备时钟。
- `--sample-gpu "stage pose live 8"` 对指定节点下唯一可见的 GPU 视图连续采样。`idle` 等待暂停稳定。结果包含覆盖率、质心和颜色差异，`changed=-1` 表示没有可比较的前一帧。详见[渲染测试](NATIVE.md#gpu)。
- 默认禁止外部网络。`--test-http-port 12345` 只允许内置 HTTP 和 WebSocket 访问 `127.0.0.1:12345`，仍受清单约束。使用 `--test-audio` 进行静音测试。附加原生库仍须可信。

## 阅读性能跟踪

```sh
mise exec -- zig-out/bin/nz --headless --trace --tsx examples/Counter.tsx --press "Increment (+1)"
mise exec -- zig-out/bin/nz --smoke-test --trace --tsx examples/Showcase.tsx
mise exec -- zig-out/bin/nz --headless --trace --tsx examples/Counter.tsx --await-first-mount 5000
mise exec -- zig-out/bin/nz --bench examples/Showcase.tsx
```

`--trace` 输出到标准错误。先按 `trigger` 找到关心的输入，再用同一编号关联 `commit`、`mount` 和 `mount_work`。以按钮更新为例，可先看 `creates` 是否为零，再看 `texts`、`outer_layout` 和 `cell_layouts` 判断改动范围。

| 记录 | 解释 |
| --- | --- |
| `build`、`dispatch_us` | 编译或读归档，随后是初始求值或事件与响应式处理 |
| `commit_us` | 应用操作、布局、列表、单元格和差异输出。`bind_us`、`measure_us`、`text_us` 已包含在对应阶段内 |
| `mount` | `queue_us` 是等主线程的时间，`mount_us` 是 AppKit 应用批次的时间。纯无窗口模式没有这条记录 |
| `mount_work` | 准备、收尾、桌面操作及各类操作计数。`slowest`、`node`、`peak_us` 给出最慢单项，耗时已计入 `mount_us` |
| `snapshot` | 离屏显示、位图缓存、PNG 编码分别计时，编码耗时不含写文件 |
| `ca_complete`、`display_tick` | 交互窗口的 Core Animation 完成和显示回调。多次挂载可能合并，不能据此计算屏幕掉帧 |

`--await-first-mount` 排除读归档、建面板和真正显示。`--bench` 统计项目编译、首次求值与提交，存在列表时再模拟 100 次滚动，绘制前丢弃挂载批次。做耗时对比时关闭跟踪，固定 ReleaseFast、硬件和输入。另见[列表对比](LIST_PERFORMANCE.md)和[TSX 对比](TSX_COMPARISON.md)。

交互开发时可用 `--fps` 或 `NSH_FPS=1` 显示监视器，`collapsed` 和 `hidden` 控制显示方式。TSX 侧 `perfStats()` 在首个一秒样本前及关闭后返回 `null`，空闲应用可能显示零帧。
