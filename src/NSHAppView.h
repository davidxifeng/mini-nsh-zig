#pragma once
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// One trusted NSHB app in a host-owned view hierarchy. Main thread only.
/// Create NSApplication first. The host retains control of its window and event loop.
NS_SWIFT_UI_ACTOR
@interface NSHAppView : NSView
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// Mount asynchronously. Use a separate absolute directory per active view.
/// Pass nil for storage that survives reloads but ends at stop.
- (nullable instancetype)initWithFrame:(NSRect)frame
                                bundle:(NSData *)bundle
                      storageDirectory:(nullable NSURL *)directory NS_DESIGNATED_INITIALIZER;

/// Whether the host window's first responder belongs to this app, including
/// a shared field editor. Does not imply that the host window is key.
@property(nonatomic, readonly) BOOL containsFirstResponder;

/// YES means enqueued. A failed evaluation keeps the current app and shows
/// the error inside this view. The next successful reload clears it.
- (BOOL)reloadBundle:(NSData *)bundle;

/// Disconnect callbacks, join the engine and flush storage. Safe to repeat.
/// Inside a mount or display callback, cleanup completes at the end of that pass.
/// Removing a view for reparenting does not stop it. A stopped view is inert.
- (void)stop;
@end

NS_ASSUME_NONNULL_END
