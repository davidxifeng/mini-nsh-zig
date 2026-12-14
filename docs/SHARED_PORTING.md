# 共享用例在 macOS 上的回放

上游 7 组共享脚本原本面向手机。这里使用 390 × 844 的 macOS 测试视口，保留原始 TSX、资源和清单，逐项区分可移植的行为、桌面差异和平台排除。结果来自 Zig 对上游脚本的执行。真实 iPhone 和 macOS 原生呈现需要单独观察。

<a id="acceptance-at-d9266d3fc"></a>

## M4 验收结果

参考提交 `d9266d3fc`，Zig 实现 `cda4d84`。TSX 和移除暂存源码后的 NSHB 分别通过下表各项。隔离模式为每个用例创建独立虚拟机和数据目录，完整应用模式在同一组原始 `App.tsx` 里按顺序切换。断言已计入步骤，两种模式的断言数相同。

| 组别 | 适用 / 选中 | 隔离步骤 | 完整应用步骤 | 断言 | 含桌面调整的用例 |
| --- | ---: | ---: | ---: | ---: | ---: |
| base | 105/105 | 3,462 | 3,567 | 2,700 | 10 |
| core | 31/31 | 346 | 377 | 293 | 1 |
| events | 13/13 | 231 | 244 | 139 | 0 |
| layout | 9/9 | 317 | 326 | 314 | 0 |
| modules | 23/27 | 163 | 186 | 131 | 0 |
| paint | 20/20 | 629 | 649 | 577 | 1 |
| props | 24/24 | 326 | 350 | 296 | 2 |
| 合计 | 225/229 | 5,474 | 5,699 | 4,450 | 14 |

加上 27 个 Mac 专用用例得到 [252 个适用用例](MACOS_PORTING.md#m4-results)。`covers` 的 1,774 行描述预期范围，不能加到断言数里。

## 为什么排除 4 项，又调整 14 项

四个 `modules` 脚本明确要求不同的平台身份，保留在[导入检查](UPSTREAM_IMPORTS.md)和完整清单中。

| 用例 | 原始预期 |
| --- | --- |
| `mod-desktop` | 桌面服务不可用，无法创建桌面窗口 |
| `mod-device` | iOS 手机身份与移动端平台选择 |
| `mod-ios` | iOS 环境 |
| `mod-mobile` | 移动端原生标签页 |

225 个适用用例中，211 个保留全部原始动作和断言。13 个使用[驱动里的平台预期](../scripts/shared_replay.py)，涉及菜单锚点、悬停、窄屏列、可点击滚动条、键盘、输入配置与材质。`base-date-picker` 保留原断言，增加桌面时间确认操作和检查。

原始 4,501 项断言扣除 54 项平台排除，余下 4,447 项。其中 4,404 项照用，43 项替换成桌面预期。另替换 10 个动作，增加 8 步，其中 3 项是断言，因此最后为 4,450 项。修改行保留理由与原行号。用 `--original` 重跑这 14 项时，每种加载方式有 11 项不匹配，3 项受手机属性阻塞。两种结果分开记录。

## 复现与筛选

在仓库根目录运行，默认参考目录为 `../native-shell`。脚本使用临时主目录和 UTC。先运行全量隔离回放生成 JSON，再按需要筛选。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mkdir -p .cache
mise exec -- python3 scripts/shared_replay.py --json .cache/shared.json
mise exec -- python3 scripts/shared_replay.py --gallery --json .cache/shared-apps.json
mise exec -- python3 scripts/shared_replay.py --case 'base/base-nav-*' --json .cache/nav.json
mise exec -- python3 scripts/shared_replay.py --dependency nsh.WebView --compare .cache/shared.json --json .cache/web.json
mise exec -- python3 scripts/shared_replay.py --gate --json .cache/shared-gate.json
```

- `--case` 支持通配符。`--dependency` 可传公开名称或 `@focus`、`@input`、`@animation`、`@scroll`、`@layout`、`@reload`。动态调用和再导出可能无法通过静态依赖找到，公共层改动应扩大范围。
- `--gate` 核对[已审阅的用例 ID](../scripts/shared_gate.txt)、数量和输入哈希。省略它可在完整隔离报告中看到 4 个排除项。参考版本更新时单独复查脚本、清单和资源。
- JSON 保留每个加载方式的判定、首个差异行、未执行指令和反向依赖。遇到未知指令或确认不完整时不能把已通过的前缀算作整条通过。[24 个负向对照](../scripts/test_shared_replay.py)检查失败能否停在预期位置。
- 共享驱动采用上游的近似文字宽度、即时滚动和遍历顺序。脚本合成的图片事件、着色器回读、缺少 Canvas 渲染器的完整应用和离屏 TextKit 结果都有边界。像素、真实手势与时间另测。

## 版本变化与实现线索

旧参考 `e6c09eac4` 有 227 项，M3 时 147 项可链接，行为结果为 22 项通过、52 项失败、149 项阻塞、4 项排除。M4 在相同输入上通过 223 个适用脚本。`0ebec9123` 和 `d9266d3fc` 各增加一个共享脚本，得到当前的 229 项。具体变化见[原始计数](history/SHARED_PORTING.md#entry-measurements)与[版本对照](history/SHARED_PORTING.md#reviewed-reference-changes)。

| 要排查的领域 | 先核对什么 | 实验日志 |
| --- | --- | --- |
| 导航、Dock、滚动条和表格 | 路由身份、键控子树、滚动坐标和虚拟化范围 | [共享实现](history/SHARED_PORTING.md#implementation-evidence) |
| 布局与绘制 | 命中顺序、变换和异步渲染器回调 | [绘制与命中](history/SHARED_PORTING.md#paint-and-hit-testing) |
| 系统与环境 | 通知、扩展、地区、语言和设备选择 | [本地化](history/SHARED_PORTING.md#internationalization) |
| 颜色、图表与动画 | 颜色空间、坐标轴、标记所有权和时间推进 | [颜色](history/SHARED_PORTING.md#color-spaces) · [图表](history/SHARED_PORTING.md#plot-series-recorder) |
| 编辑、差异与终端 | 可见行、选区、折叠、滚动和会话释放 | [编辑器](history/SHARED_PORTING.md#editor-row-queries) · [差异](history/SHARED_PORTING.md#diffview-text-review) · [终端](history/SHARED_PORTING.md#terminal-emulator) |
| 富文本 | 文档结构、事务、历史和编辑宿主 | [富文档模型](history/SHARED_PORTING.md#rich-document-model) |
