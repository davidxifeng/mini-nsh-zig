// A test-only native module observes the unmodified interaction app. No JS
// exports, system event taps, accessibility privileges or global key bindings.
#import "Live.h"
#include "native.h"

static NSWindow *mainWindow;
static NSTextField *field;

// Leave the system input source untouched. This optional Pinyin test must
// see marked text from the input method before sending a selection key.
static void compose(void) {
    static BOOL reference;
    NSWindow *window = NSApp.keyWindow;
    NSView *root = window.contentView;
    NSTextView *editor = (NSTextView *)field.currentEditor;
    if (step >= 2) CHECK(editor && window.firstResponder == editor && window == mainWindow);
    switch (step) {
        case 0:
            WAIT_FOR(findView(root, @"累计提交 0 次，仅保存次数"));
            mainWindow = window;
            field = (NSTextField *)findView(root, @"主窗口输入框");
            CHECK([field isKindOfClass:NSTextField.class]);
            if (!field.currentEditor) key(window, 48, @"\t", 0);
            break;
        case 1:
            WAIT_FOR(editor && window.firstResponder == editor && (reference || findView(root, @"主窗口 · 已聚焦")));
            fprintf(stderr, "[live] input source=%s\n", editor.inputContext.selectedKeyboardInputSource.UTF8String ?: "-");
            key(window, 45, @"n", 0);
            break;
        case 2: key(window, 34, @"i", 0); break;
        case 3: key(window, 4, @"h", 0); break;
        case 4: key(window, 0, @"a", 0); break;
        case 5: key(window, 31, @"o", 0); break;
        case 6: {
            if (reference && editor.hasMarkedText)
                return finish("only the native control received marked text");
            if ([editor.string isEqual:@"nihao"] && !editor.hasMarkedText) {
                // Allow asynchronous input contexts to update the client.
                if (deadline - NSProcessInfo.processInfo.systemUptime > 1.8) return;
                if (reference) return finish("blocked: both fields received literal Latin text");
                // Distinguish a responder bug from an input source in Latin
                // mode, or an IME that ignores process-local key events.
                reference = YES;
                field = [[NSTextField alloc] initWithFrame:NSMakeRect(20,20,300,32)];
                [root addSubview:field];
                CHECK([window makeFirstResponder:field]);
                step = 1;
                return;
            }
            WAIT_FOR(editor.hasMarkedText && findView(root, @"主窗口 · 组合中"));
            NSRect anchor = [editor firstRectForCharacterRange:editor.markedRange actualRange:NULL];
            CHECK(anchor.size.height > 0 && NSPointInRect(anchor.origin,
                  [window convertRectToScreen:[field convertRect:NSInsetRect(field.bounds,-2,-2) toView:nil]]));
            key(window, 49, @" ", 0);
            break;
        }
        case 7:
            WAIT_FOR(!editor.hasMarkedText && findView(root, @"主窗口 · 已聚焦"));
            CHECK([editor.string isEqual:@"你好"] && findView(root, @"累计提交 0 次，仅保存次数"));
            key(window, 36, @"\r", 0);
            break;
        case 8:
            WAIT_FOR(findView(root, @"累计提交 1 次，仅保存次数"));
            CHECK(findView(root, @"主窗口提交 1 次 · 快捷键 0 次") && [editor.string isEqual:@"你好"]);
            return finish(NULL);
    }
    ++step;
}

static void advance(void) {
    NSWindow *window = NSApp.keyWindow;
    NSView *root = window.contentView;
    NSTextView *editor = (NSTextView *)field.currentEditor;
    switch (step) {
        case 0:
            WAIT_FOR(findView(root, @"累计提交 0 次，仅保存次数"));
            mainWindow = window;
            field = (NSTextField *)findView(root, @"主窗口输入框");
            CHECK([field isKindOfClass:NSTextField.class]);
            if (!field.currentEditor) key(window, 48, @"\t", 0);
            break;
        case 1:
            if (deadline - NSProcessInfo.processInfo.systemUptime < 0.1 && editor &&
                window.firstResponder == editor && findView(root, @"主窗口 · 未聚焦"))
                return finish("field editor became first responder but onFocus was not dispatched");
            WAIT_FOR(editor && window.firstResponder == editor && findView(root, @"主窗口 · 已聚焦"));
            fprintf(stderr, "[live] input source=%s\n", editor.inputContext.selectedKeyboardInputSource.UTF8String ?: "-");
            [editor setMarkedText:@"桜" selectedRange:NSMakeRange(1,0) replacementRange:NSMakeRange(NSNotFound,0)];
            break;
        case 2: {
            WAIT_FOR(editor.hasMarkedText && findView(root, @"主窗口 · 组合中"));
            NSRect rect = [editor firstRectForCharacterRange:editor.markedRange actualRange:NULL];
            CHECK(rect.size.height > 0 && NSPointInRect(rect.origin,
                  [window convertRectToScreen:[field convertRect:NSInsetRect(field.bounds,-2,-2) toView:nil]]));
            CHECK([field.cell isAccessibilitySelectorAllowed:@selector(accessibilityPerformConfirm)]);
            CHECK([field.cell accessibilityPerformConfirm]);
            break;
        }
        case 3:
            WAIT_FOR(!editor.hasMarkedText && findView(root, @"主窗口 · 已聚焦"));
            CHECK([editor.string isEqual:@"桜"] && findView(root, @"主窗口提交 0 次 · 快捷键 0 次"));
            key(window, 36, @"\r", 0);
            break;
        case 4:
            WAIT_FOR(findView(root, @"主窗口提交 1 次 · 快捷键 0 次"));
            CHECK(editor && window.firstResponder == editor);
            key(window, 40, @"k", NSEventModifierFlagCommand);
            break;
        case 5:
            WAIT_FOR(findView(root, @"主窗口提交 1 次 · 快捷键 1 次"));
            key(window, 35, @"P", NSEventModifierFlagCommand | NSEventModifierFlagShift);
            break;
        case 6:
        case 11: {
            // Panels are nonactivating by default. Repeating the command calls
            // Window.get("panel").focus() on the already visible panel.
            NSWindow *panel = nil;
            for (NSWindow *candidate in NSApp.windows)
                if (candidate.visible && findView(candidate.contentView, @"辅助窗口输入框")) panel = candidate;
            WAIT_FOR(panel);
            CHECK(window == mainWindow && !panel.keyWindow);
            key(window, 35, @"P", NSEventModifierFlagCommand | NSEventModifierFlagShift);
            break;
        }
        case 7:
            WAIT_FOR(window != mainWindow && findView(root, @"辅助窗口输入框"));
            field = (NSTextField *)findView(root, @"辅助窗口输入框");
            CHECK([field isKindOfClass:NSTextField.class]);
            if (!field.currentEditor) key(window, 48, @"\t", 0);
            break;
        case 8:
            WAIT_FOR(editor && window.firstResponder == editor && findView(root, @"辅助窗口 · 已聚焦"));
            [editor insertText:@"你好" replacementRange:NSMakeRange(NSNotFound,0)];
            CHECK([editor accessibilityPerformConfirm]);
            key(window, 40, @"k", NSEventModifierFlagCommand);
            break;
        case 9:
            WAIT_FOR(findView(root, @"辅助窗口提交 1 次 · 快捷键 1 次") &&
                     findView(mainWindow.contentView, @"累计提交 2 次，仅保存次数"));
            CHECK([editor.string isEqual:@"你好"] && findView(mainWindow.contentView, @"主窗口提交 1 次 · 快捷键 1 次"));
            [window performClose:nil];
            break;
        case 10:
            WAIT_FOR(window == mainWindow);
            CHECK([[(NSTextField *)findView(root, @"主窗口输入框") stringValue] isEqual:@"桜"]);
            key(window, 35, @"P", NSEventModifierFlagCommand | NSEventModifierFlagShift);
            break;
        case 12:
            WAIT_FOR(window != mainWindow && findView(root, @"辅助窗口提交 0 次 · 快捷键 0 次"));
            CHECK(findView(root, @"累计提交 2 次，仅保存次数"));
            CHECK([[(NSTextField *)findView(root, @"辅助窗口输入框") stringValue] isEqual:@""]);
            [window performClose:nil];
            break;
        case 13:
            WAIT_FOR(window == mainWindow);
            return finish(NULL);
    }
    ++step;
}

static JSValue unused(const MiniCall *call, const void *method, void **out) { return JS_UNDEFINED; }
static void drop(void *instance) {}
const MiniPlugin *mini_nsh_plugin_v1(void) {
    static const MiniExport empty = {0};
    static const MiniPlugin plugin = {.abi=1, .specifier="interaction-probe", .exports=&empty,
                                      .invoke=unused, .drop_instance=drop};
    if (getenv("NSH_TEST_ACTIVE_WINDOW")) {
        previous = NSWorkspace.sharedWorkspace.frontmostApplication;
        dispatch_async(dispatch_get_main_queue(), ^{ startProbe(getenv("NSH_TEST_PINYIN") ? compose : advance); });
    }
    return &plugin;
}
