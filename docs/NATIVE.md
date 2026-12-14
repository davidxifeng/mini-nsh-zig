# 原生适配器与渲染

先选接入方向。TSX 调用少量同步 Zig 函数时，从 [`nz init --template zig`](CLI.md#zig-extensions) 开始。已有 Native Shell Rust 模块、原生类或自定义渲染器时，使用本页的动态库接口。要在现有 AppKit 应用里显示 TSX，参阅[宿主嵌入](EMBEDDING.md)。

## 加载已有的 Rust 模块

使用 Python 3.11+ 和 Cargo，选用可信的、导出 `__nsh_native_module` 的 NSH 0.8 或 0.9 应用 crate。[构建脚本](../scripts/build_native.py) 把动态库和对应的 TypeScript 声明写入 `.cache/native/<包名>/`，在标准输出打印库路径。缓存齐备时可以加 `--offline`。

```sh
mise exec -- zig build -Doptimize=ReleaseFast
plugin=$(mise exec -- python3 scripts/build_native.py ../mymd)
mise exec -- zig-out/bin/nz --native "$plugin" --check-imports ../mymd/App.tsx
mise exec -- python3 scripts/native_apps.py "$plugin"
```

`--check-imports` 会载入扩展描述并检查导入，不会执行应用入口。最后一行才会在临时笔记库运行应用。每个模块名提供一个 `--native`。用底层 `--compile` 和 `--bytecode` 时两次都要传库路径。项目级 `nz build` 和 `nz run` 另有[配套库机制](CLI.md#shipping-the-result)。

原生代码与宿主共享进程和权限，动态库在进程存续期间保持映射。各虚拟机分别拥有实例，同一 VM 内静态导入与 `nativeModule(name)` 共享模块身份。

### 调用顺序与生命周期

[ABI 头文件](../src/js/native.h)和[加载器](../src/js/qjs_native.inc)定义接口，当前宿主接受 v1 至 v7。JS 操作在引擎线程执行，调用参数只在本次调用期间有效。更新适配器接口后需重新构建库。

| 版本 | 关注点 |
| --- | --- |
| v2、v3 | 每个 VM 有独立模块上下文。保留的 JS 函数可直接调用、延后投递或等待 Promise，VM 销毁前使句柄失效 |
| v4 | 原生读文件时同时检查应用声明与宿主提供的根。读取 `${homeDir}` 下的模型需额外传 `--home-dir` |
| v5 | [ModuleCx](../tests/native/callbacks/ModuleOps.ts) 支持无返回值的同步操作和带结果的 Promise 操作。先按序发布桌面命令批次，再执行 Promise 后续逻辑。AppKit 应用批次后才跑主线程闭包 |
| v6 | [原生对话框](../tests/native/callbacks/Dialogs.tsx)与 JS 提示共用当前窗口队列，可取消当前或排队中的请求 |
| v7 | 在调度轮次同步外观、系统深色偏好和语言环境，清空覆盖值后回到系统设置 |

`CallCx::start` 发起的工作在首次轮询前参与 `--await-native`，等后续特定事件可用 `--await-text`。返回的 `Stop` 可主动取消订阅，作用域销毁也会清理。下列回归覆盖参数类型、回调顺序、Promise 成败、类循环引用和退出清理。

```sh
probe=$(mise exec -- python3 scripts/build_native.py tests/native/callbacks)
mise exec -- python3 scripts/native_callbacks.py "$probe"
```

## 将 NSView 用作 TSX 组件

每个组件实例对应一个 NSView。宿主负责位置、外观装饰和辅助功能。未注册的名称会留下空视图。JS 端声明属性和事件，原生端实现 [MiniNshComponent](../src/platform/apple/component.h)，通过 `mini_nsh_components_v1` 导出名称到类的字典。

```tsx
import { mount, nativeComponent, signal, type NativeComponentRef } from "nsh";

const Badge = nativeComponent<{ title?: string }, { inspect: string }>(
  "app.badge", { props: ["title"], events: ["inspect"] }
);
const badge = signal<NativeComponentRef | null>(null);
mount(() => <Badge title="桜" ref={badge} onInspect={text => console.log(text)} />);
```

挂载后可从事件回调调用 `badge()?.command("inspect", {key: "sample"})`。每个界面创建时保存已注册类的快照，同名项取最后一次注册，`nsh/` 前缀由框架保留。

所有视图方法都在主线程调用。属性删除传 `nil`，显式空值传 `NSNull`。上下文允许从任意线程发送事件或报告首选尺寸，显式样式尺寸优先。卸载后迟到的消息会被丢弃。可对照 [Badge.m](../tests/native/components/Badge.m) 和 [App.tsx](../tests/native/components/App.tsx)，运行 `mise exec -- python3 scripts/components.py`。

## 动画与 Canvas

`AnimatedValue` 或 `createAnimatedValue` 创建标量，可以直接绑定样式、绘制参数和数值型着色器 uniform。Zig 时间线支持 timing、spring、decay、关键帧及串并行组合。中断和取消见[并行动画用例](../tests/compat/Parallel.tsx)。

```tsx
import { AnimatedValue, Canvas, Easing, mount } from "nsh";

mount(() => {
  const x = new AnimatedValue(0);
  void x.timing(100, {duration: 400, easing: Easing.linear});
  return <Canvas style={{width: 120, height: 20}} draw={cx => {
    cx.fillStyle = "#d94b76";
    cx.fillRect(x, 0, 20, 20);
  }}/>;
});
```

- 图层透明度和变换由显示回调驱动，每帧可以跳过 JS 和 Flex 布局。`LayoutAnimation.configureNext` 作用于下一次布局提交，`ref.animateLayout()` 可限定到单个视图。中断后从当前显示位置继续，布局查询返回已提交的目标。见[布局动画](../tests/compat/LayoutAnimation.tsx)。
- [Canvas.draw](../tests/compat/Canvas.tsx) 测量完成后执行，尺寸或依赖信号变化时重新记录命令。Quartz 用最新的数值动画参数重放。路径和命中检测见[椭圆用例](../tests/compat/CanvasEllipse.tsx)。
- [drawImage](../tests/compat/CanvasImage.tsx) 支持归档位图、Base64 图片和已缓存图片。获准访问的远程位图先用 `await Image.prefetch(url)`，缓存淘汰后需重新预取。绘制过程不做网络或文件 I/O。源矩形按像素，目标尺寸考虑资源倍率。`OffscreenCanvas.convertToBlob()` 可导出 PNG。
- 普通 `Image` 支持本地资源、数据 URL、SVG、文件路径与 SF Symbols，`objectFit` 可选 `contain`、`cover` 和 `fill`。尺寸、着色与错误回调见[图片加载用例](../tests/compat/ImageLoad.tsx)。

<a id="gpu"></a>

## Metal 与 GPU 视图

原生适配器通过 [`mini_nsh_gpu_v4`](../src/platform/apple/gpu.h) 提供渲染、事件和工作线程唤醒。直接依赖 `nsh-gpu` 的 crate 默认启用，也可传 `--gpu` 或 `--no-gpu`。注册表、模型句柄和 wgpu 对象留在同一动态库。接口变化后应重新构建适配器。

- `gpuView<P, E>(name, {props, events})` 生成组件。属性以 JSON 传入，只发送变化项。渲染器按发出顺序回传事件，引擎忽略已经卸载的节点和上一代 VM 的消息。数值属性还可传动画表达式，变化时通过 `set_animated_number` 接收浮点采样。
- `Shader` 使用 WGSL 函数 `shade(uv: vec2f) -> vec4f`。更换源码时在工作线程编译，当前源码首帧触发一次 `onReady`。只修改 uniform 不会替换源码。用 `shadersAvailable()` 检查提供方与 Metal 设备。没有匹配的渲染器时仍可挂载子节点。
- 可见图层优先使用共享 IOSurface，快照测试走 RGBA 回读。离屏样本可比较暂停、恢复、尺寸、遮挡、资源释放与图像变化，无法推断屏幕实际呈现时间。

在有 Metal、Clang 和 Python Pillow 的 Mac 上，从仓库根目录运行。移除 `--studio ../livliv-nsh` 可只查独立组件。以下测试无需开启摄像头或麦克风。

```sh
livliv=$(mise exec -- python3 scripts/build_native.py ../livliv-nsh/ext/livliv-nsh-native --features camera)
mise exec -- python3 scripts/gpu.py "$livliv" --studio ../livliv-nsh --output .cache/studio
mise exec -- python3 scripts/graphics.py --sakura ../sakura --gpu "$livliv"
probe=$(mise exec -- python3 scripts/build_native.py tests/native/gpu-events)
mise exec -- python3 scripts/gpu_events.py "$probe"
```

完整应用中的模型切换、暂停与回收见[应用验证](MACOS_PARITY.md)。
