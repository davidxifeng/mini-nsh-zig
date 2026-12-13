#import <UserNotifications/UserNotifications.h>

// A delegate belongs to one published shell. Apple calls its completion
// handlers on arbitrary queues. Resolve the weak owner only on main.
@interface NshNotifications : NSObject <UNUserNotificationCenterDelegate>
@property(nonatomic,weak) NshShell *shell;
@property(nonatomic,strong) UNUserNotificationCenter *center;
@property(nonatomic,weak) id<UNUserNotificationCenterDelegate> previous;
@end

static BOOL own_notification(UNNotificationRequest *request) {
    return [request.content.userInfo[@"nsh"] isEqual:@YES];
}

@implementation NshNotifications
- (void)detach {
    if (_center.delegate == self) _center.delegate = _previous;
    _shell = nil;
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))finish {
    if (!own_notification(notification.request)) {
        id<UNUserNotificationCenterDelegate> previous = _previous;
        if ([previous respondsToSelector:_cmd]) [previous userNotificationCenter:center willPresentNotification:notification withCompletionHandler:finish];
        else finish(UNNotificationPresentationOptionNone);
        return;
    }
    if (@available(macOS 11.0,*)) finish(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList | UNNotificationPresentationOptionSound);
    else finish(UNNotificationPresentationOptionAlert | UNNotificationPresentationOptionSound);
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
 didReceiveNotificationResponse:(UNNotificationResponse *)response
          withCompletionHandler:(void (^)(void))finish {
    UNNotificationRequest *request = response.notification.request;
    if (!own_notification(request)) {
        id<UNUserNotificationCenterDelegate> previous = _previous;
        if ([previous respondsToSelector:_cmd]) [previous userNotificationCenter:center didReceiveNotificationResponse:response withCompletionHandler:finish];
        else finish();
        return;
    }
    if ([response.actionIdentifier isEqual:UNNotificationDefaultActionIdentifier]) {
        NSString *identifier = request.identifier;
        dispatch_async(dispatch_get_main_queue(),^{ [self.shell notificationPressed:identifier]; });
    }
    finish();
}
@end

void macos_notifications_install(void **owner, NshMacSurface *s, const NshMacRequest *ctx, NshMacAnswer answer) {
    if (!s || s->offscreen || s->childClose || !NSBundle.mainBundle.bundleIdentifier) return;
    NshShell *shell = ensure_shell(owner,s,ctx,answer);
    NshNotifications *service = [NshNotifications new];
    service.shell = shell;
    service.center = UNUserNotificationCenter.currentNotificationCenter;
    service.previous = service.center.delegate;
    shell.notifications = service;
    service.center.delegate = service;
}

typedef void (^NshNotificationReply)(NSString *);

static void notification_permission(UNUserNotificationCenter *center, NshNotificationReply reply) {
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        switch (settings.authorizationStatus) {
            case UNAuthorizationStatusNotDetermined: reply(@"default"); break;
            case UNAuthorizationStatusDenied: reply(@"denied"); break;
            default: reply(@"granted"); break;
        }
    }];
}

void macos_notification(void *owner, const uint8_t *data, size_t len, const NshMacRequest *ctx, NshMacAnswer answer) {
    NshShell *session = (__bridge NshShell *)owner;
    UNUserNotificationCenter *center = session.notifications.center;
    if (!center || session.closed || session.offscreen) {
        answer(ctx,1,(const uint8_t *)"unavailable",11);
        return;
    }
    NSDictionary *cmd = alert_json(data,len);
    NSString *op = cmd[@"op"];
    NshMacRequest request = *ctx;
    __weak NshShell *weak = session;
    NshNotificationReply reply = ^(NSString *value) {
        dispatch_async(dispatch_get_main_queue(),^{
            NshShell *shell = weak;
            if (shell && !shell.closed)
                answer(&request,1,(const uint8_t *)value.UTF8String,[value lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
        });
    };
    if ([op isEqual:@"permission"]) {
        notification_permission(center,reply);
    } else if ([op isEqual:@"request"]) {
        [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionBadge | UNAuthorizationOptionSound
                              completionHandler:^(BOOL granted, NSError *error) {
            notification_permission(center,reply);
        }];
    } else if ([op isEqual:@"show"]) {
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.title = cmd[@"title"];
        content.body = cmd[@"body"];
        content.userInfo = @{@"nsh":@YES};
        if (![cmd[@"silent"] boolValue]) {
            NSString *file = [cmd[@"sound"] lastPathComponent];
            content.sound = file.length ? [UNNotificationSound soundNamed:file] : UNNotificationSound.defaultSound;
        }
        UNNotificationRequest *item = [UNNotificationRequest requestWithIdentifier:cmd[@"id"] content:content trigger:nil];
        [center addNotificationRequest:item withCompletionHandler:^(NSError *error) { reply(error ? @"" : @"shown"); }];
    } else if ([op isEqual:@"close"]) {
        NSArray *ids = @[cmd[@"id"]];
        [center removePendingNotificationRequestsWithIdentifiers:ids];
        [center removeDeliveredNotificationsWithIdentifiers:ids];
        reply(@"");
    } else if ([op isEqual:@"all"]) {
        // Remove only our local notifications. Native app modules can
        // own other delivered and pending requests in this same bundle.
        dispatch_group_t group = dispatch_group_create();
        dispatch_group_enter(group);
        [center getPendingNotificationRequestsWithCompletionHandler:^(NSArray<UNNotificationRequest *> *requests) {
            NSMutableArray *ids = [NSMutableArray array];
            for (UNNotificationRequest *r in requests) if (own_notification(r)) [ids addObject:r.identifier];
            if (ids.count) [center removePendingNotificationRequestsWithIdentifiers:ids];
            dispatch_group_leave(group);
        }];
        dispatch_group_enter(group);
        [center getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *delivered) {
            NSMutableArray *ids = [NSMutableArray array];
            for (UNNotification *n in delivered) if (own_notification(n.request)) [ids addObject:n.request.identifier];
            if (ids.count) [center removeDeliveredNotificationsWithIdentifiers:ids];
            dispatch_group_leave(group);
        }];
        dispatch_group_notify(group,dispatch_get_main_queue(),^{ reply(@""); });
    } else if ([op isEqual:@"badge"]) {
        NSNumber *count = cmd[@"count"];
        NSApp.dockTile.badgeLabel = count.unsignedIntValue ? count.stringValue : nil;
        reply(@"");
    } else answer(ctx,-1,NULL,0);
}
