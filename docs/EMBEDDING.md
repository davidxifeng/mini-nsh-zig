# 在 AppKit 中嵌入 TSX 界面

已有 macOS 应用可以用 [NSHAppView](../src/NSHAppView.h) 加载以 `mount` 为根的 TSX 内容。宿主管理 `NSApplication`、事件循环、窗口、代理和菜单。每个视图独占一个引擎线程、QuickJS 实例、控件树、重载队列和存储。改变大小或把视图移到另一个容器时，引擎继续运行。

## 一起构建运行库与字节码

按[源码构建说明](../README.md)准备依赖，在同一份源码中构建 CLI 和动态库。NSHB 字节码依赖 QuickJS 版本，只加载由兼容版本生成且来源可信的内容。应用逻辑在宿主进程内执行。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- zig build embed -Doptimize=ReleaseFast
mise exec -- zig-out/bin/nz --compile examples/Counter.tsx -o zig-out/Counter.nshbc
```

| 构建产物 | 宿主配置 |
| --- | --- |
| `zig-out/include/NSHAppView.h` | 将 `zig-out/include` 加入头文件搜索路径 |
| `zig-out/lib/libmini_nsh.dylib` | 将 `zig-out/lib` 加入库搜索路径，链接 AppKit 和 `-lmini_nsh`，复制库到 `Contents/Frameworks` |
| `zig-out/Counter.nshbc` | 复制到 `Contents/Resources` |

将可执行文件的运行路径设为 `@executable_path/../Frameworks`，先签名内嵌动态库，再签名应用。默认目标是构建机架构和 macOS 14.0。

## 在主线程挂载

先创建 `NSApplication`，再为每个应用视图准备单独的容器。这个例子同步读取小文件。较大的归档可在工作线程读取，再把 `NSData` 交回主线程。

```objc
#import <NSHAppView.h>

static NSHAppView *mountCounter(NSView *parent, NSURL *storage) {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"Counter" withExtension:@"nshbc"];
    NSData *code = url ? [NSData dataWithContentsOfURL:url] : nil;
    if (!code) return nil;
    NSHAppView *app = [[NSHAppView alloc] initWithFrame:parent.bounds
                                                bundle:code
                                      storageDirectory:storage];
    if (!app) return nil;
    app.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [parent addSubview:app];
    return app;
}
```

## 管理状态和生命周期

1. 为每个活动视图指定**独立的存储目录**，传入绝对文件 URL。持久化文件为 `storage.json`。传 `nil` 则使用内存存储。两种方式都能让 `Storage` 跨重载保留。
2. 宿主决定哪个窗口拥有**键盘焦点**。`app.containsFirstResponder` 会检查包括共享字段编辑器在内的响应链。只有当前拥有响应者的视图参与快捷键匹配。滚轮、缩放和旋转按手势所在视图路由。
3. 调用 `[app reloadBundle:code]` **请求重载**，返回 `YES` 表示请求已入队。求值和挂载异步进行，失败时保留旧界面并在视图内显示错误，重试成功后换成新的 JS 状态。求值期间已写入的存储和外部操作不会自动回滚。
4. **永久移除视图前**，在主线程调用 `[app stop]`，可重复调用。通常会等待引擎结束并刷新存储。若在挂载或显示回调里调用，立即拒绝新重载，等当前处理结束再清理。只从容器移除视图不会自动停止引擎，主线程释放视图时会停止。

## 适用范围和验证

嵌入入口使用隔离的系统服务，不开放 `Window.open`、原生插件和桌面权限配置。需要自己管理托盘、应用菜单和激活策略时，使用[独立应用](CLI.md)。宿主提前拦截事件或自行实现模态导航的场景仍待验证。

构建完成后可以离屏复验。[双视图宿主](../tests/macos/embed/Host.m) 只依赖安装后的头文件和库，检查两种重载和退出顺序。[Counter 宿主](../tests/macos/embed/Counter.m) 检查临时签名和移动位置后的加载。

```sh
mise exec -- python3 scripts/test_embed.py
mise exec -- python3 scripts/test_embed_bundle.py
```

前台焦点、并行动画与手势另见[交互验收](../tests/macos/interaction/README.md)和 [M5 记录](MACOS_PORTING.md#appkit-host-embedding)。
