# 公开 API 与类型声明对照

用例来自 Native Shell `d9266d3fc286fed2facaf1702803fdcae1a6b7c9`，SDK 声明和运行时名称来自本机安装的 `nsh 0.9.0 (24aaed6)`。两者版本不同。源码注册表见[导入检查](UPSTREAM_IMPORTS.md)，脚本执行情况见[M4 回放](MACOS_PORTING.md#m4-results)。

## 模块、全局变量与类型

分数表示两端同名的数量占参考集合的比例。运行时用 `nsh test` 和无窗口的 Zig 实例导入同一批模块，并要求 Zig 从 TSX 和移除源码后的 NSHB 得到相同的名称。`global` 只探测参考声明列出的 `globalThis` 值。`If` 和 `Each` 按值计数，JSX 语法另测。`nsh/test` 只比较声明。额外导出指仅 Zig 提供的名称。

| 范围 | 运行时同名 | 额外导出 | 声明值 | 声明类型 |
| --- | ---: | ---: | ---: | ---: |
| `global` | 52/52 | 0 | 52/52 | 42/56 |
| `buffer` | 5/5 | 0 | 5/5 | 2/2 |
| `crypto` | 18/18 | 0 | 18/18 | 8/8 |
| `path` | 13/13 | 0 | 13/13 | 1/3 |
| `url` | 9/9 | 0 | 9/9 | 3/4 |
| `zlib` | 21/21 | 0 | 21/21 | 5/5 |
| `console` | 1/1 | 0 | 1/1 | — |
| `nsh` | 84/84 | 22 | 84/84 | 187/304 |
| `nsh/base` | 221/221 | 11 | 221/221 | 284/371 |
| `nsh/base/plot` | 17/17 | 0 | 17/17 | 33/37 |
| `nsh/desktop` | 12/12 | 4 | 12/12 | 27/44 |
| `nsh/mobile` | 7/7 | 0 | 7/7 | 11/12 |
| `nsh/web` | 1/1 | 0 | 1/1 | 2/2 |
| `nsh/updater` | 10/10 | 3 | 10/10 | 9/9 |
| `nsh/i18n` | 4/4 | 0 | 4/4 | 4/4 |
| `nsh/test` | — | — | 0/16 | 0/51 |
| `net` | 3/3 | 0 | 3/3 | 2/2 |
| `os` | 5/5 | 0 | 5/5 | — |
| `fs/promises` | 12/12 | 2 | 12/12 | 2/4 |
| `websocket` | 3/3 | 0 | 3/3 | 2/2 |
| `process` | 8/8 | 4 | 8/8 | 9/9 |

### 运行时缺失的名称

探测到的参考名称都能找到。成员签名和实际行为需要另行验证。

<a id="macos-application-scope"></a>

## macOS 应用范围

M4.1 单列了 371 项未匹配的其他平台属性和 111 个 `nsh/test` 驱动方法。排除项包括 `android`、`ios`、`web`、`windows`、`ContextMenu.preview`、`NavPage.hidesBottomBarWhenPushed` 和 iOS 事件 `ContextMenu.onPreviewPress`。桌面与 macOS 专用字段仍计入应用范围。

| 成员 | 应用范围内同名 | 范围内缺失 | 排除项中同名 | 排除项中缺失 |
| --- | ---: | ---: | ---: | ---: |
| 方法 | 1076/1076 | 0 | 0 | 111 |
| 组件属性 | 4829/4917 | 88 | 79 | 371 |
| 事件 | 1844/1844 | 0 | 0 | 1 |

按组件和属性名计，仍缺 88 项，涉及 24 个[待补属性名](BACKLOG.md)。`allowNavigation`, `aspectRatio`, `children`, `codeBlockLanguageLabel`, `contentBackground`, `copyText`, `desktop`, `display`, `focusMode`, `includeChildren`, `language`, `macos`, `nativeID`, `placeholder`, `placeholders`, `renderDock`, `renderEmpty`, `rulers`, `selectionMenu`, `sharedBounds`, `sharedElement`, `sharedTransition`, `showOnlyCurrent`, `showOnlyWhenEditable`。

<a id="declaration-members"></a>

## 全平台声明成员

按公开对象和成员名统计，包含继承、别名、平台字段和测试驱动。方法包括导出值、实例、显式原型和 `*Ref` 上的可调用成员。组件取大写导出中接收 `props` 的首个调用签名，`onX` 算作事件。事件参数只统计首个回调参数的第一层字段。样式覆盖 `ViewStyle`、`TextStyle`、`ImageStyle` 和 `InputStyle`。资源按通配符模块声明计。索引签名可能允许未列名的字段。

| 成员 | 同名 | 缺失示例（至多三项） |
| --- | ---: | --- |
| 方法 | 1076/1187 | `nsh/test.App#accessibility`, `nsh/test.App#audio`, `nsh/test.App#back` |
| ↳ 除 `nsh/test` 外 | 1076/1076 | — |
| ↳ `nsh/test` | 0/111 | `nsh/test.App#accessibility`, `nsh/test.App#audio`, `nsh/test.App#back` |
| 组件属性 | 4908/5367 | `nsh.Canvas.android`, `nsh.Canvas.nativeID`, `nsh.Canvas.selectionMenu` |
| 事件 | 1844/1845 | `nsh/base.ContextMenu.onPreviewPress` |
| 事件参数字段 | 11592/11592 | — |
| 样式 | 572/572 | — |
| 资源模块 | 20/20 | — |

<a id="declared-method-calls"></a>

## 方法的参数数量和返回类别

共有 1076 个同名应用方法，其中 1065 个的参数数量和返回类别集合相同。下表逐项列出差异。不同重载分开统计，`*` 表示可变参数没有上限。返回类别区分 `any`、`unknown`、`never`、`void`、布尔值、字符串、数字和具名 Promise，其余归入 `other`。不同重载可能接受相同调用。参数类型、泛型约束、回调、Promise 内容和执行结果还需单独比较。

| 方法 | 已安装的 SDK | Zig |
| --- | --- | --- |
| `global.FormData#append` | `2..3 void` | `2 void`, `2..3 void` |
| `global.FormData#set` | `2..3 void` | `2 void`, `2..3 void` |
| `nsh/base.RichEditorSession#coordsAtPos` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#findParentNode` | `1..2 unknown` | `1..2 other` |
| `nsh/base.RichEditorSession#getAttributes` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#getMarkRange` | `2..3 unknown` | `2..3 other` |
| `nsh/base.RichEditorSession#nodeRect` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#pageCoordsAtPos` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#pageNodeRect` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#resolve` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#selectionRect` | `0 unknown` | `0 other` |

两套 SDK 均通过了[正反调用用例](../tests/compat/SDKCalls.ts)，覆盖图片和输入框样式、SVG 绘制字段、编辑器、选区、滚动条主题、流入队与组件事件参数。

## 上游文件的类型诊断

使用 TypeScript 6.0.3、严格模式、bundler 模块解析和 `skipLibCheck`，分别加载两套 SDK 新生成的默认声明，检查 256 个原始文件。未生成项目专用的主题变量和翻译。样本包含故意写错的输入及其他平台用例。已安装的 SDK 报出 114 条诊断，Zig 报出 36 条。两端对同一文件的报错可能不同，较宽松的声明也会减少报错。

| 报出诊断的一方 | 文件数 |
| --- | ---: |
| 均无 | 213 |
| 双方 | 12 |
| 仅已安装的 SDK | 31 |
| 仅 Zig | 0 |

Zig 报出诊断的文件有 `base/base-field-described-by`, `base/base-plot-paint`, `base/base-popups`, `base/base-rich-editor-extensions`, `base/base-safe-area-keyboard`, `base/base-scrollbar`, `base/base-set-theme`, `base/base-token`, `desktop/scrollbar-hover`, `paint/paint-misc`, `props/props-scroll-edge-element`, `props/props-view-styling`。

<a id="reproduce"></a>

## 复现

从仓库根目录运行，参考源码置于 `../native-shell`，确保 PATH 可找到参考 CLI `nsh`。这里的 TypeScript 编译器 API 仅用于 SDK 对照。JSON 保留两端的清单、逐条诊断和缺失或多出的名称。

```sh
mise exec -- zig build
mise exec -- npm install --prefix .cache/m4/ts --ignore-scripts --no-audit --no-fund typescript@6.0.3
mise exec -- node scripts/public_contracts.cjs --json .cache/m4/public.json --markdown docs/PUBLIC_CONTRACTS.md
```
