# NSH Interaction · macOS 双窗口验收

这是本地临时签名的验收样例。只在可信的测试 Mac 上运行。它不需要麦克风、全局快捷键或网络。输入文字只在窗口内使用，应用以 `org.mini-nsh.macos.interaction` 为标识，仅持久化累计提交次数。请用测试文字。

## 离屏复验

在解压后的目录中用 Python 3 运行以下命令。记录系统版本、架构、两个 SHA-256、退出状态和两轮步骤数。这一命令使用临时目录，验证签名并运行隐藏窗口，不会启动前台应用。收到的归档如有签名或系统安全提示，请记录原文，保留安全设置。

```sh
python3 test_bundles.py --interaction "NSH Interaction.app"
```

在源仓库中重新生成时，输出路径必须尚不存在。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- zig-out/bin/mini-nsh-zig package tests/macos/interaction -o ".cache/NSH Interaction.app"
mise exec -- python3 scripts/test_bundles.py --interaction ".cache/NSH Interaction.app"
```

## 可选的前台探测

仅在允许切换前台窗口的测试时段运行。此命令会激活样例，向当前测试进程的 AppKit 事件队列发送按键，完成后尝试恢复原前台应用。切换到其他应用会中止测试。常规 CI 不调用此命令。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- python3 scripts/check_macos_live.py --activate
```

探测使用原版 `App.tsx` 和临时存储。检查 Tab 聚焦、标记文本的插入点坐标、原生确认动作、提交和窗口级快捷键，再退出并离屏复查累计次数。还会检查显示回调和 Core Animation 事务完成回调，分别汇总耗时。多个挂载可共享同一显示回调，结果不能用于推算实际掉帧。它不会切换输入法、启用 VoiceOver 或发送全局按键。系统候选窗和实际朗读仍需人工观察。

如果当前输入法已处于拼音模式，可单独探测 `nihao` 和空格选词。若输入框只收到拉丁字母，会在同一窗口的原生 `NSTextField` 中复试。两者都未进入组合时以 77 退出，表示未验证。若只有原生对照组能组合则报告失败。

```sh
mise exec -- python3 scripts/check_macos_live.py --activate --pinyin
```

在源仓库中也可以独立测试双视图嵌入。此项会激活临时 AppKit 宿主，验证键盘焦点、快捷键、滚轮、捏合和旋转的路由，以及两个引擎的并发动画。

```sh
mise exec -- zig build embed -Doptimize=ReleaseFast
mise exec -- python3 scripts/check_macos_live.py --activate --embed
```

## 人工交互

以下操作会改变前台焦点，请在单独安排的测试时段手动打开应用。记录当前 Mac 的结果。若系统阻止打开，记录提示并停止本项测试。

| 操作 | 预期 |
| --- | --- |
| 记录初始计数。仅用键盘进入输入框，使用拼音或日文输入法输入候选词。 | 观察候选窗相对于插入点的位置。组合期间页面显示「组合中」。确认候选词后没有提交。 |
| 再按一次 Return，然后按 ⌘K。 | 当前窗口的提交和快捷键次数各增加一次。输入框保持焦点。 |
| 用 ⇧⌘P 打开辅助窗口。首次显示时焦点留在主窗口，再按一次 ⇧⌘P 聚焦辅助窗口。在该窗口输入另一段文字，按 Return 和 ⌘K。 | 主窗口草稿不变，两边的局部次数互不影响，累计提交同步增加。 |
| 使用键盘在输入框和按钮间往返，并关闭和重开辅助窗口。 | 观察焦点指示和回退位置。辅助窗口局部计数清零，主窗口草稿和累计次数保留。记录键盘导航设置。 |
| 在启用 VoiceOver 的测试环境中逐项导航，分别在组合中和提交时调用确认动作。 | 朗读「主窗口输入框」「辅助窗口输入框」及按钮名。第一次确认仅结束组合，再确认只提交一次。记录实际朗读、按键和计数。 |
| 正常退出再手动启动。 | 累计次数恢复，窗口计数均从零开始，草稿为空。 |

请按操作逐项记录通过、失败或未测。附上 Mac 型号、系统版本、输入法、辅助功能设置和首个失败步骤。这个样例使用同一个引擎的两个窗口，独立嵌入宿主和原版应用要另行验收。
