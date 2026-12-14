# TSX 与响应式更新

从 [Counter](../examples/Counter.tsx) 看一次更新。`mount` 建立组件树，每个组件在这次挂载时执行一次。`signal` 保存值，读取它的绑定会订阅变化。按钮点击后，计数文本和依赖这个值的样式会更新，其他组件保持原样。

## 让界面跟着数据变化

把下面的内容放入新项目的 `App.tsx`。执行 `nz run --headless --press 加一 --expect-text 2` 可以验证派生值更新。

```tsx
import { computed, mount, signal, Text, View } from "nsh";

function Counter() {
  const count = signal(0);
  const doubled = computed(() => count() * 2);

  return <View style={{ padding: 24, gap: 12 }}>
    <Text>{doubled()}</Text>
    <View role="button" onPress={() => count.update(n => n + 1)}>
      <Text>加一</Text>
    </View>
  </View>;
}

mount(Counter);
```

这里的关键是**在哪里读值**。如果在组件开头写 `const value = doubled()`，再渲染 `{value}`，保存的是挂载时的快照。在 JSX 绑定、`computed` 或 `effect` 中读取才能持续订阅。跨组件传递 `props` 时也应保留 getter。

| 操作 | 行为 |
| --- | --- |
| `count.set(3)`、`count.update(n => n + 1)` | 写入新值或用当前值计算，方法可直接用作回调 |
| `computed(fn)` | 只读派生值，计算函数可接收上次结果。严格相等时跳过重复通知 |
| `batch(fn)` | 合并一组写入，批次内能读到刚写入的值 |
| `untracked(fn)` | 读取时跳过依赖收集 |
| `effect(fn)`、`cleanup(fn)` | 依赖变化后重跑副作用。重跑前或所属作用域销毁时按注册的逆序清理，`onCleanup` 是同义接口 |
| `context(defaultValue)` | 用 `<Theme.Provider value={theme()}>` 提供值，后代调用 `Theme()` 读取最近一层，见[跨文件主题](../examples/counter/Heading.tsx) |

### 挂载、测量和错误恢复

- [ref](../tests/compat/Refs.tsx) 可接收回调、变量、字段或信号。`signal<NodeRef | null>(null)` 在卸载时恢复为 `null`，`signal<InputRef>()` 则清为 `undefined`。旧节点卸载不会清掉新节点的引用。
- `await node.measure()` 在布局后返回相对父节点的 `bounds` 和相对根的 `pagePosition`，后者包含引擎收到的纵向滚动偏移。节点已卸载时返回 `null`。见[测量用例](../tests/compat/Measure.tsx)。
- [ErrorBoundary](../tests/compat/Boundary.tsx) 可以捕获子树构造、绑定、effect 和事件回调中的异常。`fallback={(error, reset) => …}` 中调用 `reset()` 会重新创建子树。回退界面自身的错误交给外层，未处理的 Promise 拒绝仍是全局错误。
- 定时器通过 `cleanup(() => clearInterval(id))` 随作用域释放。延迟触发的 interval 会跳过错过的轮次。`requestAnimationFrame` 使用 macOS 显示回调，同帧各函数收到相同的单调时间戳。

### 异步数据

`resource` 跟踪数据源，在刷新或失败期间保留上次成功结果。下面的片段需要项目允许访问目标地址，详见[网络权限](MACOS.md#network)。

```tsx
import { resource, signal } from "nsh";

const path = signal<string | null>(null);
const article = resource(path, async (url, {signal}) => {
  const response = await fetch(url, {signal});
  if (!response.ok) throw Error(String(response.status));
  return response.text();
});
```

给 `path` 写入 URL 后开始请求。`false`、`null`、`undefined` 跳过加载。在绑定里用 `article()` 取值，用 `article.state()`、`article.loading()` 和 `article.error()` 读取状态。`article.refetch()` 重新发起请求，`article.mutate(value)` 只修改本地值。数据源改变或作用域销毁时会中止旧请求、忽略迟到结果。请向下传递 `signal`，无法取消的原生任务需要自行释放废弃的句柄。

## 条件、循环与长列表

| 选择 | 适用情况 | 注意事项 |
| --- | --- | --- |
| 全局 `If` | 按条件挂载子树 | 函数子节点通过访问器拿到最新真值 |
| 全局 `Each` | 全部行都要挂载的小集合 | 回调中读 `item()`、`index()`。默认以元素本身为键，替换对象时用 `key={item => item.id}`，按位置保留状态用 `key="index"` |
| 显式导入 `Each` | 兼容已有 `import { Each } from "nsh"` 的代码 | 保留按值传参的回调形式 |
| `List` | 大量滚动数据 | 仅挂载可见行和预留行，复用单元格，在绑定内读取行和索引访问器 |

[Showcase](../examples/Showcase.tsx) 演示虚拟列表。`each` 或 `of` 接受数组和有 `length`、`at(index)` 的索引源。固定高度用 `itemHeight`，动态高度用 `estimatedItemSize`（默认 48 点）。`overscan` 以单侧行数计。以下是纵向列表常见需求。

- 要**恢复阅读位置**，先在布局后调用 `await list.measureScrollPosition()` 取得首行索引和行内偏移，空列表返回 `null`。恢复时传 `scrollToIndex({index: position.index, viewOffset: -position.offset})`。要居中则用 `viewPosition: 0.5`。首次定位时 `initialScrollAtEnd` 优先于 `initialScrollIndex`，短内容仍靠上。见[定位示例](../tests/compat/ListPosition.tsx)。
- **跳转到指定偏移**时，`ScrollRef`、`ListRef` 均支持 `scrollTo({y})`，列表还有 `scrollToOffset` 和 `scrollToEnd`。`onScroll` 报告 `offset`、`size`、`contentSize` 和 `zoomScale`。[缩放示例](../tests/compat/Zoom.tsx)用 `minimumZoomScale`、`maximumZoomScale` 和 `zoomTo` 控制 Scroll，缩放中心使用未缩放的内容坐标。
- **分页加载**可用 `onLoadMoreAtStart` 和 `onLoadMore`。两者在布局后触发，阈值默认一个视口，前者等待用户滚动。向顶部插入时提供稳定的 `keyExtractor`，索引源可用 `spliceFrom(previous) => [0, 0, addedCount]` 标明纯前插，见[锚点用例](../tests/compat/ListAnchor.tsx)。
- 用 `contentClass` 和 `contentStyle` 设置**内容容器样式**，`header`、`footer`、`empty` 和 `separator` 接受 JSX 或无参工厂。固定行高时保持分隔条等高。[可见性通知](../tests/compat/ListVisibility.tsx)排除预留行，可配置可见比例和最短时间。工作量见[列表性能](LIST_PERFORMANCE.md)。

## 控件与弹层

下表中的行为组件来自 `nsh/base`。受控组件由应用接收事件并写回新状态。**两个 Input 的回调参数不同**，`nsh.Input` 的 `onChange` 收到字符串，`nsh/base` 的 `Input` 收到 `{value}`，`onSubmit` 收到 `{text}`。回车后保留焦点可用 `submitBehavior="submit"`。

| 用例 | 关键行为 |
| --- | --- |
| [Button、Switch、Progress](../tests/compat/Base.tsx) | 禁用时忽略点击。开关发出 `{checked}`，确定进度限制在 0 至 100 |
| [Tabs 与 RadioGroup](../tests/compat/Choices.tsx) | 应用写回 `selected` 或 `checked`。方向键略过禁用项，Tabs 支持 Home、End 和选中指示条 |
| [Slider](../tests/compat/Slider.tsx) | 单值或双端范围，`value` 受控、`defaultValue` 内部维护。`step={0}` 允许连续拖动，松开触发 `onChangeEnd` |
| [Command](../tests/compat/Command.tsx) 与 [Select](../tests/compat/Select.tsx) | 分组、过滤和键盘导航。超过 48 个结果时复用行 |
| [ResizablePanelGroup](../tests/compat/Resizable.tsx) | 点数约束、横纵轴与固定面板。拖动结束后报告新尺寸，手柄可设置 `handleAccessibilityLabel` |
| [Dialog](../tests/compat/Dialog.tsx) 与 [Sheet](../tests/compat/Sheet.tsx) | 顶层模态限制 Tab 范围。Dialog 的取消通知和实际关闭分开。Sheet 退出时保持挂载，允许反向打开 |
| [Popover](../tests/compat/Popover.tsx) 与 [Menu](../tests/compat/Menu.tsx) | 绑定触发器或锚点，空间不足时翻转。系统菜单栏和原生右键菜单请用 [nsh/desktop](MACOS.md) |
| [Tooltip](../tests/compat/Tooltip.tsx) | 默认悬停 500 ms，已显示后 300 ms 内切换触发器可略过等待。手动控制用 `delay={Infinity}` 和 `open` |
| [AlertDialog.show](../tests/compat/Alerts/App.tsx) | 当前窗口独立排队，等待 `{action, value}`。给 Escape 配置取消按钮。无窗口测试要显式回答 |

## 编辑器和 Markdown

[Editor](../tests/compat/Editor.tsx) 支持 `defaultValue`，或组合 `value` 与 `onChange` 做受控编辑。行从 0 开始，列按 UTF-16 计。原生端向 JS 镜像发送变动范围，公开回调接收完整当前值。

- [语法着色](../tests/compat/EditorSyntax.tsx)按语法名、扩展名或文件名选择，`highlighting={false}` 关闭。装饰可以设置 `token`，显式颜色优先。
- [补全](../tests/compat/EditorCompletion.tsx)用 `presentCompletions(id, items, incomplete)` 回复请求。替换标签保留原文供搜索、复制和撤销，光标移入时显示源码。见[诊断标记](../tests/compat/EditorAnnotations.tsx)。
- [布局查询](../tests/compat/EditorLayout.tsx)在处理排队的布局和滚动后返回插入点、可见范围和选区几何。`minRows` 和 `maxRows` 控制自适应高度。[搜索](../tests/compat/EditorSearch/App.tsx)每个文档最多收集 10,000 项。
- [RichEditor 写作模式](history/MACOS_PARITY.md#writing-sessions)另测结构化编辑、撤销与文件保存。复杂操作的限制见[待办事项](BACKLOG.md)。

`TextView` 接受 `markdown`、`html` 或 `document`。`parse` 和 `parseHtml` 生成块和行内模型，`plainText` 提取文本。长文可以先解析一次，再用动态行高列表展示。

```tsx
import { List, mount } from "nsh";
import { TextView } from "nsh/base";

const article = TextView.parse("# 笔记\n\n一段**加粗**的文字。");
mount(() => <List each={article.blocks} estimatedItemSize={40} style={{height:360}}>
  {block => <TextView document={{blocks:[block()]}} selectable links="report"
    onLinkPress={event => console.log(event.url)} />}
</List>);
```

脚注需要将 `document.footnotes` 各项的子块追加到行数据。独立图片可用打包资源或 Base64，笔记库图片在应用层解析。代码块与 Editor 共用[语法着色器](../tests/compat/CodeSyntax.tsx)。持续追加 Markdown 时启用 `options={{streaming:true}}`，已稳定的块会复用。后续引用定义或不兼容编辑可能触发重读，用 `--trace` 的 `markdown_bytes` 检查实际解析量。

## 主题、样式和无障碍

在 `nsh.json` 设置 `"theme": "theme.json"` 或内联 `cssVars`，配合 `appearance` 的 `light`、`dark`、`system`。参考[主题目录](../tests/compat/Theme)。归档携带主题。`nz types` 和 `nz check` 生成 `.nsh/types/nsh/tokens.d.ts`。

- `token(name)` 响应式返回 `#rrggbbaa` 颜色、点数、字体名或 `undefined`。`setTheme(theme)` 校验两套配色，传 `null` 恢复内置主题。`colorScheme()` 跟踪配色变化。
- 工具类支持 `bg-panel`、`border-primary/50`、`rounded-(--radius)` 和 `dark:hover:bg-blue-600` 等写法。主题变量支持数字、px、rem、颜色和变量引用，只覆盖部分 CSS 语法。
- 内外边距可使用 `env(safe-area-inset-top)`、`env(keyboard-inset-height)` 及与长度相加的 `calc`。macOS 的安全区和键盘占位值为零。
- `platform.select` 依次查找 `macos`、`desktop`、`native`、`default`，只有 `undefined` 才继续。`reduceMotion()` 和 `screenReaderEnabled()` 独立跟踪系统设置。可用 `motion-safe:`、`motion-reduce:` 控制样式。离屏模拟见[环境用例](../tests/compat/Environment.tsx)。

## 编译范围

[编译器](../src/tsx/compiler.zig)将 JSX 转为 `nsh:rt` 调用，并擦除一部分 TypeScript 语法。类型检查由 [nz check](CLI.md#project-types) 单独完成。组件名建议使用 PascalCase，先导入再使用别名，避免局部变量遮蔽宿主标签名。完整词法解析和任意 TypeScript 变换仍有限制。

- 支持命名、别名、命名空间与类型导入，常见泛型、断言和片段。片段不会引入额外宿主视图。可对照[语法](../tests/compat/Syntax.tsx)、[泛型](../tests/compat/Generics.tsx)、[声明](../tests/compat/Declarations.tsx)和[枚举与命名空间](../tests/compat/RuntimeTypes.tsx)用例。
- `split(props, ["label"])` 拆分自有可枚举属性并保留 getter。展开从左向右合并，表达式在构造时求值。转发宿主子节点时显式写 `{props.children}`，`If`、`Each`、`List` 的特殊属性也应显式传入。
- 常量 `View` 和 `Text` 子树可编成[模块内模板](../src/tsx/static.zig)，每次克隆分配独立节点 ID。动态表达式、回调、ref 和展开保留常规求值方式。见[模板复挂用例](../tests/compat/Templates.tsx)和[编译器对比](TSX_COMPARISON.md)。
