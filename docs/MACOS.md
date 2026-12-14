# macOS 窗口与系统服务

独立应用通常从 `nsh` 导入通用能力，从 `nsh/desktop` 导入窗口、应用菜单和托盘。可在[生成的声明](../types/nsh.d.ts)查签名，在 [tests/compat](../tests/compat) 查行为。已有 AppKit 宿主请先看[嵌入限制](EMBEDDING.md)。

## 选择窗口模型

| 需求 | 入口 | 共享与隔离 |
| --- | --- | --- |
| 一个普通窗口 | `mount(App)` | 宿主创建隐式主窗口 |
| 控制标题、最小尺寸、激活和边框 | [`<Window>`](../tests/compat/DesktopWindow.tsx) | 声明主窗口，内容使用自己的视口 |
| 浮层、预览、快捷提问 | `Window.open(render, options)` | 与主窗口共享虚拟机、模块和信号，各自拥有布局根和清理作用域 |
| 独立运行的设置页 | `--app-window` | 一个独立子引擎，共享归档和应用存储，通过消息交换状态 |
| 现有应用中的局部界面 | [NSHAppView](EMBEDDING.md) | 每个视图一个引擎，窗口归宿主管理 |

```tsx
import { mount, Text, View } from "nsh";
import { Window } from "nsh/desktop";

function preview() {
  Window.open(() => <Text>预览内容</Text>, {
    id: "preview", kind: "popup", defaultSize: {width: 420, height: 240},
    closeOnEscape: true, closeOnBlur: true
  });
}

mount(() => <View role="button" onPress={preview}><Text>预览</Text></View>);
```

- 在渲染期间取得并保存 `currentWindow()`，后续通过引用设置标题、聚焦或关闭。任意时刻可用 `Window.get(id)` 查找。`windowSize()` 跟踪内容尺寸，`titleBar()` 返回标题栏预留空间。`restoreBounds` 按项目路径和窗口 ID 保存位置。
- 重复打开同一个 ID 会拿到同一句柄。关闭父窗口会关闭子窗口。原生首帧回报前可能没有窗口状态，关闭后 `state()` 返回 `null`。纯无窗口模式不提供原生状态。
- `displays()` 报告屏幕 ID、完整和可见边界、缩放、刷新率与缺口。原点在主屏左上，向下为正，单位为点。无窗口测试初始无屏幕，`--display 1440x900` 模拟屏幕变化，`--resize` 单独改变视口。
- `keymap.bind` 在窗口内默认绑定该窗口，在窗口外或指定 `scope: "app"` 时全应用生效。显式 `scope: "window"` 需要窗口上下文。组合输入期间按键交给输入法。见[多窗口快捷键](../tests/compat/Windows/Keys.tsx)。

### 关闭、退出和桌面菜单

没有显式退出策略时，关闭隐式主窗口并且同一批更新结束后已无窗口，应用就退出。关闭声明式主窗口或之后再关闭最后一个辅助窗口时，macOS 可以保持进程运行。清单顶层 `application.quitMode` 可指定 `platform`、`lastWindowClosed` 或 `explicit`。托盘应用可用 `explicit`，并在退出操作中调用 `Application.quit()`。

[Application.on](../tests/compat/Application/App.tsx) 监听 `reopen`、`openFiles`、`lastWindowClosed`、`quitRequest` 和 `quit`，返回取消订阅函数。实现退出前保存时，检查实际写入和最终进程状态，见 [mymd 验证](MACOS_PARITY.md#mymd-data-safety)。

| API | 用法与资源释放 |
| --- | --- |
| [Menu.setApplicationMenu](../tests/compat/DesktopMenu.tsx) | 配置子菜单、勾选、禁用、快捷键和选中回调。标准角色走 AppKit 响应链，传 `null` 恢复原菜单 |
| [Menu.popup](../tests/compat/DesktopPopup.tsx) | 用 `onContextMenu` 事件的 `pagePosition` 打开原生右键菜单，关闭或选中后 Promise 完成 |
| [Tray.set](../tests/compat/Tray/App.tsx) | 设置图标、标题、提示和菜单，传 `null` 移除。移除托盘后应用可能仍在运行 |
| [GlobalShortcut.register](../tests/compat/GlobalShortcut.tsx) | 等待布尔结果确认注册成功，用 `unregister` 或 `unregisterAll` 释放 |
| `Application.launchAtLogin()` | 查询打包应用的登录项。仅在用户变更偏好时调用 `setLaunchAtLogin`。开发、无窗口和离屏运行均不改系统登录项 |

## 清单权限

声明 `capabilities` 后，按需列出使用的服务。顶层的 `application` 控制启动策略，`capabilities.application` 决定脚本能否管理主窗口、菜单、托盘、全局快捷键和退出策略。下面的例子只为笔记目录授权读写，允许选择文件、访问剪贴板和打开 HTTPS 链接。

```json
{
  "application": { "quitMode": "explicit" },
  "capabilities": {
    "application": true,
    "windows": { "max": 2 },
    "fs": { "read": ["${dataDir}/notes"], "write": ["${dataDir}/notes"] },
    "picker": true,
    "clipboard": true,
    "openUrl": { "schemes": ["https"] }
  }
}
```

`windows.max` 包括主窗口，可用 `kinds` 和 `levels` 限制窗口种类与层级。覆盖窗口和鼠标穿透需额外的 `overlay: true`，屏保层级需明确列出。原生扩展可直接调用系统 API，只加载可信代码。

### 文件、选择器和剪贴板

- `path` 提供 POSIX 路径操作。`os.platform()` 和 `os.arch()` 返回如 `macos`、`aarch64`。`os.homedir()` 需要 `homeDir` 权限，知道路径后仍需申请文件访问权。
- [fs/promises](../tests/compat/Files/App.tsx) 提供读写、目录、元数据、重命名和删除等异步操作。`fs.read`、`fs.write` 各自列出根目录，实际路径还须在宿主提供的根内。测试用绝对路径设置 `--data-dir`、`--home-dir`、`--plugin-dir`。拒绝穿过符号链接和通过硬链接写文件。`lstat`、`readlink` 和 `unlink` 可作用于链接本身。
- 每个引擎按需启动串行文件工作线程。单次写入最多 8 MiB，读取与在途数据上限 64 MiB，最多 1,024 个未完成调用和每目录 10,000 个名称。错误会带回代码和路径。关闭引擎时取消排队任务并等待当前操作结束。
- [Picker](../tests/compat/Picker/App.tsx) 需 `picker` 权限。`pickFiles`、`pickImages` 返回所选内容，取消返回空数组。一次最多选 100 个文件，超过 `maxSize` 与 512 MiB 中较小的限制时标为 `tooLarge`。图片可限制长边并应用方向修正。`File`、`Blob` 支持切片和按需读取。
- `pickSavePath` 只返回绝对路径，取消返回 `null`。它不会创建文件或添加写权限。`openPath` 和 `revealPath` 检查传入路径与解析后的读权限，`moveToTrash` 检查写权限且拒绝移动授权根。测试模式不会启动 Finder 或移入废纸篓。
- [Clipboard 与 openUrl](../tests/compat/DesktopServices/App.tsx) 支持文本、HTML、图片、文件 URL 读取和外部链接。测试使用私有剪贴板，允许的外部链接返回 `{opened:false}`。应用未声明权限段时，这两项服务默认可用。

### 存储与子进程

`Storage` 的 `getItem`、`setItem`、`removeItem`、`keys` 和 `clear` 返回 Promise。总限额 5 MiB，键和值一起计算。写入成功表示内存已接收，后续后台合并并原子替换 `storage.json`。磁盘错误写日志，已有文件损坏时会保留原文件并拒绝操作。

源码交互模式默认存放在 `~/Library/Application Support/mini-nsh-zig/<入口路径哈希>/`。测试默认用内存，`--storage-dir` 可指定跨启动复用的临时目录。共享存储实例的引擎可用 `Storage.on("change", listener)` 监听其他引擎的修改。删除单项时值为 `null`，清空时键和值均为 `null`。相同值不重复通知，不支持多个进程共写同一文件。

[process](../scripts/process_checks.py) 的 `run` 默认超时 30 秒，每条输出流最多捕获 8 MiB。`spawn` 提供 UTF-8 流、管道输入与退出事件。每个 VM 最多 32 个子进程。`capabilities.process.execute` 按名称或绝对路径精确授权。显式 `cwd` 须位于可写根内。子进程以宿主用户权限执行，工作目录限制只影响启动位置。无窗口测试还要为每个程序提供 `--test-process NAME`。

<a id="network"></a>

## 网络、字节流与音频

未声明权限段的独立交互应用默认可访问 HTTP。声明权限后，`network.http` 可以按主机、协议、端口、方法、路径或前缀授权。重定向时重新检查。下面仅放行本机两个端点。

```json
{
  "capabilities": {
    "network": {
      "http": [
        {"host":"127.0.0.1","port":18080,"scheme":"http","methods":"GET","paths":["/health"]},
        {"host":"127.0.0.1","port":18080,"scheme":"http","methods":"POST","paths":["/v1/chat/completions"]}
      ]
    }
  }
}
```

- [HTTP](../scripts/http_checks.py) 使用临时 URLSession。拒绝访问时 `fetch` 抛出的 TypeError 携带 `ERR_ACCESS_DENIED`、`permission` 和 `resource`。读取 `response.body.getReader()` 时，跨块解码 UTF-8 要给 `TextDecoder.decode` 传 `{stream:true}`。未读数据达到 1 MiB 时暂停，低于 512 KiB 时恢复。克隆后较慢分支仍可能积压。
- 流式上传用 `ReadableStream<Uint8Array>` 和 `duplex: "half"`。在 `pull` 里生成小块，底层管道为 64 KiB。中止请求会取消生产端。307 和 308 重定向无法重放流式请求体，普通字节和 multipart 请求体仍会缓冲。
- [WebSocket](../scripts/ws_checks.py) 的握手需为对应 HTTP 或 HTTPS 路径配置 GET 权限。全局构造器默认接收 Blob，可改 `binaryType = "arraybuffer"`。显式读写及自定义握手头用 `websocket.connect`。同一连接只能同时等待一个 `read()`，正常关闭时得到 `null`，结束后调用 `dispose()`。每个 VM 共 32 个连接，单条消息和每连接发送队列上限均为 8 MiB。
- [Buffer](../tests/compat/Buffer.tsx)、文本编解码、[增量哈希](../tests/compat/Hash.tsx)、[Web Crypto 子集](../tests/compat/WebCrypto.tsx)和[流](../tests/compat/Streams.tsx)有独立用例。需要等待读者再生产时，给 ReadableStream 设置 `{highWaterMark: 0}`。
- [音频](../tests/compat/Audio/App.tsx) 需 `audio: true`。`Sound.load` 适合不超过 5 秒和 8 MiB 的短音效，`AudioPlayer` 提供预加载、进度、跳转、暂停和释放。可用 `asset:/`、音频 data URI 和已获读权限的 `file:`。远程流式播放待验。离屏测试加 `--test-audio`，只解码和推进静音时钟，不打开输出设备。

<a id="host-messages"></a>

## 宿主消息和独立子引擎

`host.params` 读取 `--host-params` 传入的 JSON 对象。`host.on` 监听事件，注册前最多暂存 256 项。取消订阅或销毁作用域后停止接收。应用通过 `capabilities.host` 声明出站名称，可用布尔值、准确名称或尾部通配符。宿主仍需判断操作是否合法。

- 引擎侧可在求值前配置 `QuickJsRuntime.channel.handler`，在引擎线程调用 `deliverHost`。没有处理器时 `host.available()` 为假，已获授权的 post 被丢弃，call 以 `ERR_FEATURE_UNAVAILABLE_ON_PLATFORM` 拒绝。
- `channel.async_handler` 收到的请求为借用数据，异步使用前要复制。工作线程通过 `Engine.hostPort()` 向原引擎代次投递 `.resolve`、`.reject` 或 `.event`。每个 VM 最多 1,024 个等待中的调用，默认超时 30 秒，`timeout: 0` 表示不设截止时间。迟到和重复回复会被忽略，销毁引擎前先停止生产者。
- mymd 的[设置窗口](../scripts/native_apps.py)按需创建独立引擎。关闭时隐藏并保留状态。`--watch` 会让两个引擎一起准备替换，一方失败时仍保留原树和消息通道。打包参数见[三款应用的命令](MACOS_PARITY.md#development-bundles)。
- 测试用 `--host-window` 配置命名空间，打开后以 `--switch-engine child` 和 `--switch-engine main` 切换，虚拟时间只推进当前 VM。`--app-window` 配合 `--await-child-close 5000` 则启动两个真实引擎线程并离屏等待。固定回复和消息历史见[宿主用例](../tests/compat/Host/App.tsx)。
