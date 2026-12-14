# Embedding a TSX app in AppKit

Use [NSHAppView](../src/NSHAppView.h) for a plain `mount` root in an existing macOS application. The host owns `NSApplication`, the event loop, windows, delegates and menus. Each view owns an engine thread, a QuickJS runtime, the mounted controls, a reload queue and a store. Resizing or moving a view between containers keeps its engine alive.

## Build and link

Use the [macOS prerequisites](../README.md#run-on-macos). Build the CLI and the optional dynamic library from the same checkout. Use only trusted bytecode produced by this build. The format depends on QuickJS, and the in-process runtime provides no security boundary for untrusted programs.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- zig build embed -Doptimize=ReleaseFast
mise exec -- zig-out/bin/mini-nsh-zig --compile examples/Counter.tsx -o zig-out/Counter.nshbc
```

Add `zig-out/include` to the host's header search path and `zig-out/lib` to its library search path. Link AppKit and `-lmini_nsh`. Copy `libmini_nsh.dylib` to `Contents/Frameworks`, set the executable's runpath to `@executable_path/../Frameworks` and put `Counter.nshbc` in `Contents/Resources`. Sign the nested library before signing the application. The default library targets macOS 14 on the build machine's architecture.

## Mount on the main thread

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

- Create `NSApplication` first. Use a dedicated parent for each view. The example reads a small local resource synchronously. For large bundles, read the bytes on a worker and pass the resulting `NSData` to the main thread.
- Give each active view a separate absolute file URL for its storage directory. The store writes `storage.json` there. Pass `nil` for in-memory storage. Both modes preserve `Storage` across reloads. A successful reload creates fresh JS state.
- Use `app.containsFirstResponder` to check the host window's responder chain, including the shared field editor. The host chooses which window is key. Embedded shortcuts only participate when that view owns the responder.
- `[app reloadBundle:code]` returns whether the request was queued. Mount and evaluation are asynchronous. A failed replacement leaves the previous tree under a local error overlay. A successful retry replaces that tree. Storage and other side effects of JS evaluation have no rollback guarantee.
- Call `[app stop]` before permanently removing a view. Repeated calls are safe. A call during a mount or display tick rejects further reloads immediately and finishes cleanup when that pass returns. Otherwise it joins the worker and flushes storage before returning. Releasing the view on the main thread also stops it.

## Scope

This entry point hosts inline content. It denies `Window.open` and leaves the application menu, tray and activation policy to the host. The runtime uses the isolated service configuration. The interface has no provision for native plugins or desktop service grants. Use the [project CLI](CLI.md) for a standalone application with those facilities. A plain host window can pass wheel, magnify and rotate events along the responder chain. The embedded root handles registered gestures inside its own view, independently of keyboard focus. Hosts that intercept events before the responder chain and modal navigation remain unqualified.

The [external Objective-C client](../tests/macos/embed/Host.m) links just the installed header and library. After both builds, run `mise exec -- python3 scripts/test_embed.py` for two independent views. Run `mise exec -- python3 scripts/test_embed_bundle.py` for [Counter](../tests/macos/embed/Counter.m) in a relocated, ad hoc signed host. For an authorized foreground session, `mise exec -- python3 scripts/check_macos_live.py --activate --embed` tests focus handoff, shortcut isolation, responder gestures and concurrent animation in a visible AppKit window. This is separate from CI. See [M5 evidence](MACOS_PORTING.md#appkit-host-embedding) for diagnostics, measurements and live checks.
