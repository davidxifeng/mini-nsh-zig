#pragma once
#import <AppKit/AppKit.h>

// An adapter may export mini_nsh_components_v1 on its own or alongside
// mini_nsh_plugin_v*. Context methods accept calls from any thread. Keeping
// the context beyond unmount is safe. Late messages are discarded.
@protocol MiniNshComponentContext <NSObject>
- (void)emit:(NSString *)name data:(id)data; // JSON, nil becomes null
- (void)setContentSize:(NSSize)size;         // points, for auto dimensions
@property(nonatomic, readonly) BOOL offscreen;
@end

// Factories are NSView subclasses. All view methods run on the main thread.
// The host owns placement, decoration and the lifetime of the child view.
@protocol MiniNshComponent <NSObject>
- (instancetype)initWithNshContext:(id<MiniNshComponentContext>)context;
- (void)setNshProp:(NSString *)name value:(id)value; // nil removes, NSNull is explicit null
@optional
- (void)nshCommand:(NSString *)name args:(id)args;
- (void)setNshAnimatedNumber:(double)value forProp:(NSString *)name;
- (void)nshWillUnmount;
@end

#ifdef __cplusplus
extern "C" {
#endif
// Names are case-sensitive. The nsh/ namespace belongs to the framework.
NSDictionary<NSString *, Class> *mini_nsh_components_v1(void);
#ifdef __cplusplus
}
#endif
