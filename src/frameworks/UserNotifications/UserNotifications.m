/* SPDX-License-Identifier: MIT */
#import <UserNotifications/UserNotifications.h>
#import <AppKit/NSApplication.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <sys/stat.h>
#include <CoreServices/UTType.h>
#include <stdlib.h>
#include <mine/notification_abi.h>
#include <mine/window_abi.h>

NSString *const UNErrorDomain = @"UNErrorDomain";
NSString *const UNNotificationDefaultActionIdentifier = @"com.apple.UNNotificationDefaultActionIdentifier";
NSString *const UNNotificationDismissActionIdentifier = @"com.apple.UNNotificationDismissActionIdentifier";

@implementation NSString (UNNotificationLocalization)
+ (NSString *)localizedUserNotificationStringForKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments {
    NSString *localized = [[NSBundle mainBundle] localizedStringForKey:key value:key table:nil];
    if (!arguments.count) return localized;
    NSMutableString *result = [NSMutableString string];
    NSUInteger argument = 0;
    NSUInteger literal = 0;
    for (NSUInteger i = 0; i < localized.length; ++i) {
        if ([localized characterAtIndex:i] != '%' || i + 1 >= localized.length) continue;
        unichar next = [localized characterAtIndex:i + 1];
        NSString *replacement = nil;
        NSUInteger consumed = 0;
        if (next == '%') {
            replacement = @"%";
            consumed = 1;
        } else if (next == '@' && argument < arguments.count) {
            replacement = arguments[argument++];
            consumed = 1;
        } else if (next >= '1' && next <= '9' && i + 3 < localized.length &&
                   [localized characterAtIndex:i + 2] == '$' &&
                   [localized characterAtIndex:i + 3] == '@' &&
                   (NSUInteger)(next - '1') < arguments.count) {
            replacement = arguments[next - '1'];
            consumed = 3;
        }
        if (replacement) {
            [result appendString:[localized substringWithRange:NSMakeRange(literal, i - literal)]];
            [result appendString:replacement];
            i += consumed;
            literal = i + 1;
        }
    }
    [result appendString:[localized substringFromIndex:literal]];
    return result;
}
@end

@implementation UNNotificationAction
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                            options:(UNNotificationActionOptions)options {
    if (!identifier.length || !title.length) return nil;
    UNNotificationAction *action = [self new];
    action->_identifier = [identifier copy];
    action->_title = [title copy];
    action->_options = options;
    return action;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return self; }
@end

@implementation UNTextInputNotificationAction
+ (instancetype)actionWithIdentifier:(NSString *)identifier title:(NSString *)title
                            options:(UNNotificationActionOptions)options
               textInputButtonTitle:(NSString *)textInputButtonTitle
               textInputPlaceholder:(NSString *)textInputPlaceholder {
    UNTextInputNotificationAction *action = [super actionWithIdentifier:identifier title:title options:options];
    if (!action) return nil;
    action->_textInputButtonTitle = [textInputButtonTitle copy];
    action->_textInputPlaceholder = [textInputPlaceholder copy];
    return action;
}
@end

@implementation UNNotificationCategory
+ (instancetype)categoryWithIdentifier:(NSString *)identifier actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intentIdentifiers options:(UNNotificationCategoryOptions)options {
    if (!identifier.length) return nil;
    NSMutableSet *identifiers = [NSMutableSet set];
    for (UNNotificationAction *action in actions) {
        if (![action isKindOfClass:[UNNotificationAction class]] ||
            !action.identifier.length || [identifiers containsObject:action.identifier]) return nil;
        [identifiers addObject:action.identifier];
    }
    UNNotificationCategory *category = [self new];
    category->_identifier = [identifier copy];
    category->_actions = [actions copy] ?: @[];
    category->_intentIdentifiers = [[NSArray alloc] initWithArray:intentIdentifiers ?: @[] copyItems:YES];
    category->_options = options;
    return category;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return self; }
@end

NSString *const UNNotificationAttachmentOptionsTypeHintKey = @"UNNotificationAttachmentOptionsTypeHintKey";
NSString *const UNNotificationAttachmentOptionsThumbnailHiddenKey = @"UNNotificationAttachmentOptionsThumbnailHiddenKey";

@interface UNNotificationAttachment ()
@property BOOL mineHideThumbnail;
@end
@implementation UNNotificationAttachment
+ (instancetype)attachmentWithIdentifier:(NSString *)identifier URL:(NSURL *)URL options:(NSDictionary *)options error:(NSError **)error {
    if (error) *error=nil;
    struct stat info;
    NSInteger reason=0;
    NSString *type=options[UNNotificationAttachmentOptionsTypeHintKey];
    if (!URL.isFileURL || stat(URL.fileSystemRepresentation,&info) || !S_ISREG(info.st_mode)) reason=100;
    if (!reason && !type) type=(__bridge_transfer NSString *)UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension,
                                  (__bridge CFStringRef)URL.pathExtension,NULL);
    if (!reason) {
        CFStringRef uti=(__bridge CFStringRef)type;
        uint64_t limit=[type isKindOfClass:NSString.class] && uti ?
            (UTTypeConformsTo(uti,kUTTypeImage) ? 10 : UTTypeConformsTo(uti,kUTTypeAudio) ? 5 :
             UTTypeConformsTo(uti,kUTTypeMovie) ? 50 : 0) : 0;
        if (!limit) reason=101;
        else if ((uint64_t)info.st_size>limit*1024*1024) reason=102;
    }
    if (reason) {
        if (error) *error=[NSError errorWithDomain:UNErrorDomain code:reason userInfo:nil];
        return nil;
    }
    UNNotificationAttachment *attachment=[self new];
    attachment->_identifier=identifier.length ? [identifier copy] : [NSUUID UUID].UUIDString;
    attachment->_URL=[URL copy];
    attachment->_type=[type copy];
    attachment.mineHideThumbnail=[options[UNNotificationAttachmentOptionsThumbnailHiddenKey] boolValue];
    return attachment;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return self; }
@end

@interface UNNotificationSound ()
@property(copy) NSString *mineName;
@end
@implementation UNNotificationSound
+ (instancetype)defaultSound {
    static UNNotificationSound *sound;
    static dispatch_once_t once;
    dispatch_once(&once,^{sound=[self new];});
    return sound;
}
+ (instancetype)soundNamed:(UNNotificationSoundName)name {
    if (!name.length || ![name.lastPathComponent isEqual:name]) return nil;
    UNNotificationSound *sound=[self new];
    sound.mineName=name;
    return sound;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return self; }
@end

@implementation UNNotificationContent
- (instancetype)init {
    if ((self = [super init])) {
        _title = _subtitle = _body = _categoryIdentifier = _threadIdentifier = _launchImageName = @"";
        _userInfo = @{};
        _attachments = @[];
    }
    return self;
}
- (UNNotificationContent *)mineCopyTo:(UNNotificationContent *)copy {
    copy->_title = _title;
    copy->_subtitle = _subtitle;
    copy->_body = _body;
    copy->_categoryIdentifier = _categoryIdentifier;
    copy->_threadIdentifier = _threadIdentifier;
    copy->_launchImageName = _launchImageName;
    copy->_userInfo = _userInfo;
    copy->_badge = _badge;
    copy->_attachments = _attachments;
    copy->_sound = _sound;
    return copy;
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    if ([self isMemberOfClass:[UNNotificationContent class]]) return self;
    return [self mineCopyTo:[UNNotificationContent new]];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    (void)zone;
    return [self mineCopyTo:[UNMutableNotificationContent new]];
}
@end

@implementation UNMutableNotificationContent
@dynamic title, subtitle, body, categoryIdentifier, threadIdentifier, launchImageName, userInfo, badge, attachments, sound;
- (void)setTitle:(NSString *)value { _title = [value copy] ?: @""; }
- (void)setSubtitle:(NSString *)value { _subtitle = [value copy] ?: @""; }
- (void)setBody:(NSString *)value { _body = [value copy] ?: @""; }
- (void)setCategoryIdentifier:(NSString *)value { _categoryIdentifier = [value copy] ?: @""; }
- (void)setThreadIdentifier:(NSString *)value { _threadIdentifier = [value copy] ?: @""; }
- (void)setLaunchImageName:(NSString *)value { _launchImageName = [value copy] ?: @""; }
- (void)setUserInfo:(NSDictionary *)value { _userInfo = [value copy] ?: @{}; }
- (void)setBadge:(NSNumber *)value { _badge = [value copy]; }
- (void)setAttachments:(NSArray *)value { _attachments=[value copy] ?: @[]; }
- (void)setSound:(UNNotificationSound *)value { _sound=[value copy]; }
@end

@implementation UNNotificationRequest
+ (instancetype)requestWithIdentifier:(NSString *)identifier content:(UNNotificationContent *)content
                              trigger:(UNNotificationTrigger *)trigger {
    if (!identifier.length || ![content isKindOfClass:[UNNotificationContent class]]) return nil;
    UNNotificationRequest *request = [self new];
    request->_identifier = [identifier copy];
    request->_content = [content copy];
    request->_trigger = trigger;
    return request;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone; return self; }
@end

@interface UNNotification ()
- (instancetype)initWithRequest:(UNNotificationRequest *)request;
@end

@implementation UNNotification
- (instancetype)initWithRequest:(UNNotificationRequest *)request {
    if ((self = [super init])) {
        _date = [NSDate date];
        _request = request;
    }
    return self;
}
@end

@interface UNNotificationResponse ()
- (instancetype)initWithNotification:(UNNotification *)notification action:(NSString *)action;
@end

@implementation UNNotificationResponse
- (instancetype)initWithNotification:(UNNotification *)notification action:(NSString *)action {
    if ((self = [super init])) {
        _notification = notification;
        _actionIdentifier = [action copy];
    }
    return self;
}
@end

@interface UNTextInputNotificationResponse ()
- (instancetype)initWithNotification:(UNNotification *)notification action:(NSString *)action text:(NSString *)text;
@end

@implementation UNTextInputNotificationResponse
- (instancetype)initWithNotification:(UNNotification *)notification action:(NSString *)action text:(NSString *)text {
    if ((self = [super initWithNotification:notification action:action])) _userText = [text copy];
    return self;
}
@end

@interface UNNotificationSettings ()
- (instancetype)initWithStatus:(UNAuthorizationStatus)status
                       options:(UNAuthorizationOptions)options
                         sound:(BOOL)sound;
@end

@implementation UNNotificationSettings
- (instancetype)initWithStatus:(UNAuthorizationStatus)status options:(UNAuthorizationOptions)options
                         sound:(BOOL)sound {
    if ((self = [super init])) {
        _authorizationStatus = status;
        _alertSetting = options & UNAuthorizationOptionAlert ? UNNotificationSettingEnabled : UNNotificationSettingDisabled;
        _soundSetting = !sound ? UNNotificationSettingNotSupported :
            (options & UNAuthorizationOptionSound ? UNNotificationSettingEnabled : UNNotificationSettingDisabled);
        _badgeSetting = UNNotificationSettingNotSupported;
    }
    return self;
}
@end

@interface MineDeliveredNotification : NSObject
@property uint32_t identifier;
@property BOOL customDismiss;
@property (strong) UNNotification *notification;
@property (copy) NSDictionary<NSString *, NSNumber *> *actionOptions;
@property (copy) NSString *activationToken;
@property (strong) UNTextInputNotificationAction *replyAction;
@end
@implementation MineDeliveredNotification
@end

static NSError *notificationError(int32_t status) {
    switch (status) {
    case MINE_NOTIFY_OK:
        return nil;
    case MINE_NOTIFY_DENIED:
        return [NSError errorWithDomain:UNErrorDomain code:1
                               userInfo:@{NSLocalizedDescriptionKey: @"Desktop notifications are not authorized."}];
    case MINE_NOTIFY_UNAVAILABLE:
        return [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOTCONN
                               userInfo:@{NSLocalizedDescriptionKey: @"The desktop notification service is unavailable."}];
    case MINE_NOTIFY_INVALID:
        return [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL
                               userInfo:@{NSLocalizedDescriptionKey: @"Invalid notification request."}];
    default:
        return [NSError errorWithDomain:NSPOSIXErrorDomain code:EIO
                               userInfo:@{NSLocalizedDescriptionKey: @"The desktop notification service rejected the request."}];
    }
}

@implementation UNUserNotificationCenter {
    dispatch_queue_t _queue;
    dispatch_source_t _eventSource;
    void *_transport;
    uint32_t _capabilities;
    UNAuthorizationStatus _authorizationStatus;
    UNAuthorizationOptions _authorization;
    NSSet<UNNotificationCategory *> *_categories;
    NSMutableDictionary<NSString *, MineDeliveredNotification *> *_byRequest;
    NSMutableDictionary<NSNumber *, MineDeliveredNotification *> *_byDaemon;
}
+ (UNUserNotificationCenter *)currentNotificationCenter {
    static UNUserNotificationCenter *center;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ center = [UNUserNotificationCenter new]; });
    return center;
}
- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("mine.user-notifications", DISPATCH_QUEUE_SERIAL);
        _categories = [NSSet set];
        _byRequest = [NSMutableDictionary dictionary];
        _byDaemon = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)mineCloseTransport {
    if (_eventSource) {
        dispatch_source_cancel(_eventSource);
#if !OS_OBJECT_USE_OBJC
        dispatch_release(_eventSource);
#endif
    }
    _eventSource = NULL;
    _transport = NULL;
    _capabilities = 0;
    [_byDaemon removeAllObjects];
    [_byRequest removeAllObjects];
}
- (int32_t)mineOpenTransport {
    if (_transport) return MINE_NOTIFY_OK;
    int32_t fd = -1;
    int32_t status = mine_host_notification_open(&_transport, &_capabilities, &fd);
    if (status != MINE_NOTIFY_OK) return status;
    _eventSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, _queue);
    if (!_eventSource) {
        mine_host_notification_close(_transport);
        _transport = NULL;
        _capabilities = 0;
        return MINE_NOTIFY_FAILED;
    }
    void *transport = _transport;
    __weak UNUserNotificationCenter *owner = self;
    dispatch_source_set_event_handler(_eventSource, ^{
        @autoreleasepool { [owner mineReceiveEvents]; }
    });
    dispatch_source_set_cancel_handler(_eventSource, ^{
        mine_host_notification_close(transport);
    });
    dispatch_resume(_eventSource);
    return MINE_NOTIFY_OK;
}
- (void)dealloc {
    [self mineCloseTransport];
#if !OS_OBJECT_USE_OBJC
    if (_queue) dispatch_release(_queue);
#endif
}
- (void)requestAuthorizationWithOptions:(UNAuthorizationOptions)options
                      completionHandler:(void (^)(BOOL, NSError *))handler {
    dispatch_async(_queue, ^{
        @autoreleasepool {
            int32_t status = [self mineOpenTransport];
            UNAuthorizationOptions supported = UNAuthorizationOptionAlert;
            if (self->_capabilities & MINE_NOTIFY_SOUND) supported |= UNAuthorizationOptionSound;
            BOOL granted = status == MINE_NOTIFY_OK && (options & supported);
            if (granted) {
                self->_authorization |= options & supported;
                self->_authorizationStatus = UNAuthorizationStatusAuthorized;
            } else if (status == MINE_NOTIFY_DENIED) {
                self->_authorization = 0;
                self->_authorizationStatus = UNAuthorizationStatusDenied;
            }
            NSError *error = granted ? nil : notificationError(status == MINE_NOTIFY_OK ? MINE_NOTIFY_DENIED : status);
            if (handler) handler(granted, error);
        }
    });
}
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings *))handler {
    if (!handler) return;
    dispatch_async(_queue, ^{
        @autoreleasepool {
            handler([[UNNotificationSettings alloc] initWithStatus:self->_authorizationStatus
                options:self->_authorization sound:(self->_capabilities & MINE_NOTIFY_SOUND) != 0]);
        }
    });
}
- (void)setNotificationCategories:(NSSet<UNNotificationCategory *> *)categories {
    NSSet *snapshot = [categories copy] ?: [NSSet set];
    dispatch_async(_queue, ^{ self->_categories = snapshot; });
}
- (void)getNotificationCategoriesWithCompletionHandler:(void (^)(NSSet<UNNotificationCategory *> *))handler {
    if (handler) dispatch_async(_queue, ^{ handler(self->_categories); });
}
- (UNNotificationCategory *)mineCategory:(NSString *)identifier {
    for (UNNotificationCategory *category in _categories)
        if ([category isKindOfClass:[UNNotificationCategory class]] &&
            [category.identifier isEqualToString:identifier]) return category;
    return nil;
}
- (void)mineForget:(MineDeliveredNotification *)record {
    [_byDaemon removeObjectForKey:@(record.identifier)];
    NSString *requestID = record.notification.request.identifier;
    if (_byRequest[requestID] == record) [_byRequest removeObjectForKey:requestID];
}
- (NSError *)mineDeliver:(UNNotificationRequest *)request {
    if (!request.identifier.length || !request.content) return notificationError(MINE_NOTIFY_INVALID);
    if (request.trigger)
        return [NSError errorWithDomain:NSCocoaErrorDomain code:3328
                               userInfo:@{NSLocalizedDescriptionKey: @"Scheduled desktop notifications are unsupported."}];
    if (!(_authorization & UNAuthorizationOptionAlert)) return notificationError(MINE_NOTIFY_DENIED);
    int32_t status = [self mineOpenTransport];
    if (status != MINE_NOTIFY_OK) return notificationError(status);

    UNNotificationContent *content = request.content;
    UNNotificationCategory *category = [self mineCategory:content.categoryIdentifier];
    NSMutableArray<NSString *> *actions = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *options = [NSMutableDictionary dictionary];
    UNTextInputNotificationAction *reply = nil;
    if (_capabilities & MINE_NOTIFY_ACTIONS) {
        [actions addObjectsFromArray:@[@"default", @"Open"]];
        options[@"default"] = @(UNNotificationActionOptionForeground);
        for (UNNotificationAction *action in category.actions) {
            if (action.options & UNNotificationActionOptionAuthenticationRequired) continue;
            if ([action isKindOfClass:UNTextInputNotificationAction.class]) {
                if (!reply && (_capabilities & MINE_NOTIFY_INLINE_REPLY)) {
                    reply = (UNTextInputNotificationAction *)action;
                    [actions addObjectsFromArray:@[@"inline-reply", action.title]];
                }
                continue;
            }
            NSString *key = [@"action:" stringByAppendingString:action.identifier];
            [actions addObjectsFromArray:@[key, action.title]];
            options[key] = @(action.options);
        }
    }
    const char **arguments = actions.count ? calloc(actions.count, sizeof(*arguments)) : NULL;
    if (actions.count && !arguments) return [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOMEM userInfo:nil];
    for (NSUInteger i = 0; i < actions.count; ++i) arguments[i] = actions[i].UTF8String;
    NSString *app = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?:
                    [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleName"] ?:
                    [NSProcessInfo processInfo].processName;
    NSString *body = content.subtitle.length && content.body.length
        ? [NSString stringWithFormat:@"%@\n%@", content.subtitle, content.body]
        : (content.subtitle.length ? content.subtitle : content.body);
    MineDeliveredNotification *previous = _byRequest[request.identifier];
    uint32_t identifier = 0;
    NSString *image=nil, *soundFile=nil;
    for (UNNotificationAttachment *attachment in content.attachments) {
        if (!attachment.mineHideThumbnail && UTTypeConformsTo((__bridge CFStringRef)attachment.type,kUTTypeImage)) {
            image=attachment.URL.path;
            break;
        }
    }
    NSString *soundName=content.sound.mineName;
    if (soundName) soundFile=[NSBundle.mainBundle pathForResource:soundName ofType:nil];
    mine_notification_delivery delivery = {
        {image.fileSystemRepresentation, soundFile.fileSystemRepresentation},
        reply.textInputButtonTitle.UTF8String, reply.textInputPlaceholder.UTF8String,
    };
    status = mine_host_notification_send_delivery(_transport, app.UTF8String, previous.identifier,
        content.title.UTF8String, body.UTF8String, arguments, actions.count,
        !content.sound || !(_authorization & UNAuthorizationOptionSound), &identifier, &delivery);
    free(arguments);
    if (status != MINE_NOTIFY_OK) {
        if (status == MINE_NOTIFY_UNAVAILABLE) [self mineCloseTransport];
        return notificationError(status);
    }
    if (previous) [self mineForget:previous];
    MineDeliveredNotification *record = [MineDeliveredNotification new];
    record.identifier = identifier;
    record.notification = [[UNNotification alloc] initWithRequest:request];
    record.actionOptions = options;
    record.replyAction = reply;
    record.customDismiss = (category.options & UNNotificationCategoryOptionCustomDismissAction) != 0;
    _byDaemon[@(identifier)] = record;
    _byRequest[request.identifier] = record;
    return nil;
}
- (void)addNotificationRequest:(UNNotificationRequest *)request withCompletionHandler:(void (^)(NSError *))handler {
    dispatch_async(_queue, ^{
        @autoreleasepool {
            NSError *error = [self mineDeliver:request];
            if (handler) handler(error);
        }
    });
}
// Immediate requests are delivered on this serial queue. Triggered requests
// are rejected by mineDeliver:, so none can remain scheduled after it returns.
- (void)getPendingNotificationRequestsWithCompletionHandler:(void (^)(NSArray<UNNotificationRequest *> *))handler {
    if (handler) dispatch_async(_queue, ^{ handler(@[]); });
}
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString *> *)identifiers {}
- (void)removeAllPendingNotificationRequests {}
- (void)mineRespond:(MineDeliveredNotification *)record action:(NSString *)identifier foreground:(BOOL)foreground
              text:(NSString *)text {
    UNNotificationResponse *response = text
        ? [[UNTextInputNotificationResponse alloc] initWithNotification:record.notification action:identifier text:text]
        : [[UNNotificationResponse alloc] initWithNotification:record.notification action:identifier];
    NSString *token = record.activationToken;
    record.activationToken = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            if (foreground && NSApp) {
                mine_window_set_activation_token(token.UTF8String);
                @try { [NSApp activateIgnoringOtherApps:YES]; }
                @finally { mine_window_set_activation_token(NULL); }
            }
            id<UNUserNotificationCenterDelegate> delegate = self.delegate;
            if ([delegate respondsToSelector:@selector(userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:)])
                [delegate userNotificationCenter:self didReceiveNotificationResponse:response withCompletionHandler:^{}];
        }
    });
}
- (void)mineReceiveEvents {
    if (!_transport) return;
    mine_notification_event event;
    while (mine_host_notification_next(_transport, &event)) {
        MineDeliveredNotification *record = _byDaemon[@(event.identifier)];
        if (!record) continue;
        if (event.kind == MINE_NOTIFY_ACTIVATION) {
            record.activationToken = [NSString stringWithUTF8String:event.text];
        } else if (event.kind == MINE_NOTIFY_ACTION) {
            NSString *key = [NSString stringWithUTF8String:event.text];
            NSNumber *options = record.actionOptions[key];
            if (!options) continue;
            NSString *identifier = [key isEqualToString:@"default"] ?
                UNNotificationDefaultActionIdentifier : [key substringFromIndex:7];
            [self mineRespond:record action:identifier foreground:(options.unsignedIntegerValue & UNNotificationActionOptionForeground) != 0 text:nil];
        } else if (event.kind == MINE_NOTIFY_REPLY) {
            UNTextInputNotificationAction *reply = record.replyAction;
            NSString *text = [NSString stringWithUTF8String:event.text];
            if (reply && text)
                [self mineRespond:record action:reply.identifier foreground:(reply.options & UNNotificationActionOptionForeground) != 0 text:text];
        } else if (event.kind == MINE_NOTIFY_CLOSED) {
            if (event.reason == 2 && record.customDismiss)
                [self mineRespond:record action:UNNotificationDismissActionIdentifier foreground:NO text:nil];
            [self mineForget:record];
        }
    }
}
- (void)mineRemove:(MineDeliveredNotification *)record {
    int32_t status = mine_host_notification_remove(_transport, record.identifier);
    if (status == MINE_NOTIFY_OK) [self mineForget:record];
    else if (status == MINE_NOTIFY_UNAVAILABLE) [self mineCloseTransport];
}
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray<NSString *> *)identifiers {
    NSArray *snapshot = [identifiers copy];
    dispatch_async(_queue, ^{
        @autoreleasepool {
            for (NSString *identifier in snapshot) {
                MineDeliveredNotification *record = self->_byRequest[identifier];
                if (record && self->_transport) [self mineRemove:record];
            }
        }
    });
}
- (void)removeAllDeliveredNotifications {
    dispatch_async(_queue, ^{
        @autoreleasepool {
            for (MineDeliveredNotification *record in [self->_byRequest allValues])
                if (self->_transport) [self mineRemove:record];
        }
    });
}
- (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray<UNNotification *> *))handler {
    if (!handler) return;
    dispatch_async(_queue, ^{
        @autoreleasepool {
            NSMutableArray *notifications = [NSMutableArray array];
            for (MineDeliveredNotification *record in [self->_byRequest allValues])
                [notifications addObject:record.notification];
            handler([notifications copy]);
        }
    });
}
@end
