# TSX 编译器对比

这次实验比较**单个 TSX 模块生成 JavaScript 的成本**，另用独立用例观察静态模板对归档大小和首次提交的影响。若要判断应用启动、交互和屏幕呈现，请看[应用验证](MACOS_PARITY.md)与[性能跟踪](TESTING.md)。

## 版本与测量方法

2026-12-12，Apple M3，macOS 27.0.1，Zig 0.17.1，Rust 1.100.1。Zig 实现为 `c26abfd`，参考为 [Native Shell `efc5ad354`](https://github.com/longbridge/nsh/tree/efc5ad3546a0b1d7dae739624cc8fd72a9daf937)，使用 Oxc 0.153.0。后续版本的测量见 [M4.1 回归](history/MACOS_PORTING.md#m41-final-regression-and-cost)。

- 同一 ReleaseFast 驱动每个进程测一份源码和一个编译器。Zig 路径调用带源码位置的 `compileLocated`，参考路径通过仅用于测量的 Rust 动态库调用 `nsh_bundler::compile_module("App.tsx", source, &[])`，关闭打包。应用无需链接这份库或 Oxc。
- 每个进程读一次源码，先输出一个验证样本，至少预热 25 次且达到 50 ms，再计时 300 次。包含每次分配与释放，排除进程启动、读文件、校验、类型检查、模块链接、QuickJS 执行和渲染。
- 两条路径都追踪源码位置。参考实现还构建作用域、检查原生导入、处理更多 TS 转换并生成完整源码映射。结果无法单独归因于语言、解析器或 C ABI。
- `/usr/bin/time -l` 给出进程峰值 RSS，含驱动、动态库和分配器开销。尾延迟和小差异可能随运行波动。参考构建曾提示 rust-objcopy 剥离调试符号失败，动态库仍可正常加载。

## 单模块结果

时间列按“中位数 / p95”列出，单位为微秒。内存和未压缩 JS 大小列均先列 Zig、后列参考实现。

| 模块 | Zig µs | NSH µs | 峰值 RSS MiB | JS 字节数 |
| --- | ---: | ---: | ---: | ---: |
| Counter | 40 / 42 | 138 / 148 | 2.20 / 5.42 | 7,117 / 6,949 |
| Tasks | 39 / 44 | 160 / 171 | 2.19 / 5.52 | 7,966 / 8,317 |
| Showcase | 32 / 34 | 153 / 166 | 2.20 / 5.58 | 7,650 / 7,922 |
| Syntax | 10 / 12 | 34 / 39 | 2.08 / 5.00 | 1,342 / 1,314 |
| Reactive | 14 / 15 | 67 / 71 | 2.11 / 5.31 | 2,359 / 3,045 |
| Refs | 13 / 13 | 44 / 48 | 2.06 / 5.12 | 2,394 / 2,046 |
| Exports | 11 / 12 | 19 / 19 | 1.97 / 4.50 | 1,378 / 1,356 |
| Assertions | 6 / 6 | 19 / 19 | 2.03 / 4.84 | 720 / 755 |
| Generics | 8 / 9 | 28 / 31 | 2.05 / 4.95 | 927 / 1,017 |
| Templates | 7 / 7 | 43 / 52 | 2.09 / 5.16 | 1,322 / 1,768 |
| Declarations | 6 / 7 | 18 / 20 | 2.03 / 4.84 | 658 / 717 |
| RuntimeTypes | 9 / 10 | 拒绝编译 | 2.05 / — | 2,234 / — |
| Measure | 10 / 11 | 36 / 40 | 2.06 / 4.98 | 1,653 / 1,586 |
| NSH core-reactive | 18 / 21 | 81 / 89 | 2.09 / 5.30 | 3,625 / 4,097 |
| 1,000 个静态 Text 元素 | 301 / 326 | 1602 / 1694 | 3.62 / 6.78 | 29,041 / 60,047 |

## 静态模板对完整挂载的影响

[编译器](../src/tsx/compiler.zig)自底向上收集静态 View 和 Text，复用模块内相同描述。[QuickJS 桥接](../src/js/qjs_template.inc)校验前序数据并缓存已解码样式和字符串。每次克隆分配新节点 ID，以 `CreateTemplate` 提交。动态父节点仍可包含静态子树。

上表的合成树在 Zig 引入模板前后，生成 JS 从 172,615 降到 29,041 字节，约减少 83%。另一个实验把同样的 1,000 个带样式 Text 放入 `mount`，交替启动 `73c53de` 和 `c7f725a` 两版 ReleaseFast，分别丢弃两次预热，报告每版 20 次运行的中位数。

| 完整挂载用例 | 引入模板前 | 引入模板后 |
| --- | ---: | ---: |
| NSHB 归档 | 652,826 B | 36,030 B |
| 项目编译，含 QuickJS 字节码 | 6.587 ms | 1.689 ms |
| 首次求值与提交 | 21.370 ms | 20.903 ms |

两版都通过末行文本断言，各有 4,002 个操作、6,006 个挂载项、1,003 个节点和 1,000 次文字测量。归档大小和项目编译时间明显下降，首次提交差异较小。

### 批量创建与单行测量

后续对比 `2c69708` 时，批量创建和根插入把操作数从 4,002 降到 2，挂载项、节点数和文字测量次数不变。单独合批未显示明确的耗时收益。

再给可单行容纳的短 ASCII 文本增加 CoreText 快速路径后，中位数从 22.270 ms 降至 19.801 ms。`c26abfd` 的复测为 22.721 → 19.960 ms，同轮项目编译从 1.739 增至 1.822 ms。归档保持 36,030 B。换行、Unicode 和尾随空格仍用完整排版。CI 用 2,990 种组合核对测量结果。以上数据只适用于这一重文本负载，未测 AppKit 呈现。

## 语法覆盖

驱动用 Oxc 按普通 ES 模块再次解析生成的 JS。通过代表能生成语法有效的代码，模块解析、原生 API 和运行行为仍需[兼容性测试](TESTING.md)。

| 有效输入 | Zig | NSH |
| --- | ---: | ---: |
| 本地示例和运行时用例 | 13/13 | 12/13 |
| 上游 `tests/compat/cases/core` 顶层 TSX | 32/32 | 32/32 |
| 定向语法探测 | 16/16 | 16/16 |
| 合成静态树 | 1/1 | 1/1 |

旧 Zig 基线在上游模块中通过 24/32，定向探测通过 7/16。以下几类语法曾使上游模块失败。

| 语法 | 对应用例 |
| --- | --- |
| 确定赋值断言 `let rows!: ListRef` | core-list-initial-end、core-list-position、web-evaluate、web-load |
| 非空断言 `kept!` | core-canvas、core-primitives |
| 带类型的剩余参数 `...args: unknown[]` | core-error-boundary |
| 泛型调用中的对象类型实参 | core-gpu-view |

两端都处理了泛型箭头函数、映射类型、`satisfies`、片段、模板插值、正则与纯类型导入。Zig 另覆盖枚举、命名空间、构造参数属性、环境声明和重载签名。参考实现拒绝 RuntimeTypes 命名空间内可变的 `export let`，Zig 用实时访问器处理。样本集中于已知边界，不能推广为完整 TypeScript 支持率。

两个故意写错的输入中，双方都拒绝不匹配的结束标签。缺少初始化表达式时，参考实现解析阶段报错，Zig 生成无效 JS，由独立解析器或运行时 QuickJS 发现。

## 在 macOS 复现

准备 Python 3、本机参考源码及其已填充的 Cargo 缓存。[对比脚本](../scripts/tsx/compare.py)将上游锁文件复制到忽略目录，离线构建参考库，保持参考仓库只读。改变参考提交会改变待测内容。

```sh
NSH_ROOT=../native-shell mise exec -- python3 scripts/tsx/compare.py
mise exec -- zig build -Doptimize=ReleaseFast
NSH_ROOT=../native-shell mise exec -- scripts/compat.sh
mise exec -- python3 scripts/tsx/templates.py
```

`templates.py` 可接收旧版 ReleaseFast 可执行文件路径进行配对。挂载结果写入 `.cache/template-mount.json`，单模块耗时、大小、拒绝原因和首个无效位置写入 `.cache/tsx-comparison/report.json`。用例检查语法和工作量，不设置绑定某台机器的耗时阈值。
