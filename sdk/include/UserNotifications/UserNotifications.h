/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

typedef NSUInteger UNAuthorizationOptions;
enum {
    UNAuthorizationOptionBadge = 1 << 0,
    UNAuthorizationOptionSound = 1 << 1,
    UNAuthorizationOptionAlert = 1 << 2,
};

typedef NSInteger UNAuthorizationStatus;
enum {
    UNAuthorizationStatusNotDetermined,
    UNAuthorizationStatusDenied,
    UNAuthorizationStatusAuthorized,
};

typedef NSInteger UNNotificationSetting;
enum {
    UNNotificationSettingNotSupported,
    UNNotificationSettingDisabled,
    UNNotificationSettingEnabled,
};

typedef NSUInteger UNNotificationActionOptions;
enum {
    UNNotificationActionOptionAuthenticationRequired = 1 << 0,
    UNNotificationActionOptionDestructive = 1 << 1,
    UNNotificationActionOptionForeground = 1 << 2,
};

typedef NSUInteger UNNotificationCategoryOptions;
enum {
    UNNotificationCategoryOptionCustomDismissAction = 1 << 0,
};

FOUNDATION_EXPORT NSString *const UNErrorDomain;
FOUNDATION_EXPORT NSString *const UNNotificationDefaultActionIdentifier;
FOUNDATION_EXPORT NSString *const UNNotificationDismissActionIdentifier;

@interface NSString (UNNotificationLocalization)
+ (NSString *)localizedUserNotificationStringForKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments;
@end

@interface UNNotificationAction : NSObject <NSCopying>
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSString *title;
@property (readonly) UNNotificationActionOptions options;
+ (instancetype)actionWithIdentifier:(NSString *)identifier
                              title:(NSString *)title
                            options:(UNNotificationActionOptions)options;
@end

@interface UNTextInputNotificationAction : UNNotificationAction
@property (readonly, copy) NSString *textInputButtonTitle;
@property (readonly, copy) NSString *textInputPlaceholder;
+ (instancetype)actionWithIdentifier:(NSString *)identifier
                              title:(NSString *)title
                            options:(UNNotificationActionOptions)options
               textInputButtonTitle:(NSString *)textInputButtonTitle
               textInputPlaceholder:(NSString *)textInputPlaceholder;
@end

@interface UNNotificationCategory : NSObject <NSCopying>
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) NSArray<UNNotificationAction *> *actions;
@property (readonly, copy) NSArray<NSString *> *intentIdentifiers;
@property (readonly) UNNotificationCategoryOptions options;
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray<UNNotificationAction *> *)actions
                     intentIdentifiers:(NSArray<NSString *> *)intentIdentifiers
                               options:(UNNotificationCategoryOptions)options;
@end

typedef NSString *UNNotificationSoundName;
FOUNDATION_EXPORT NSString *const UNNotificationAttachmentOptionsTypeHintKey;
FOUNDATION_EXPORT NSString *const UNNotificationAttachmentOptionsThumbnailHiddenKey;
@interface UNNotificationAttachment : NSObject <NSCopying>
+ (instancetype)attachmentWithIdentifier:(NSString *)identifier URL:(NSURL *)URL
                                 options:(NSDictionary *)options error:(NSError **)error;
@property(readonly, copy) NSString *identifier, *type;
@property(readonly, copy) NSURL *URL;
@end
@interface UNNotificationSound : NSObject <NSCopying>
+ (instancetype)defaultSound;
+ (instancetype)soundNamed:(UNNotificationSoundName)name;
@end

@interface UNNotificationContent : NSObject <NSCopying, NSMutableCopying> {
@protected
    NSString *_title;
    NSString *_subtitle;
    NSString *_body;
    NSString *_categoryIdentifier;
    NSString *_threadIdentifier;
    NSString *_launchImageName;
    NSDictionary *_userInfo;
    NSNumber *_badge;
    UNNotificationSound *_sound;
    NSArray<UNNotificationAttachment *> *_attachments;
}
@property (readonly, copy) NSString *title;
@property (readonly, copy) NSString *subtitle;
@property (readonly, copy) NSString *body;
@property (readonly, copy) NSString *categoryIdentifier;
@property (readonly, copy) NSString *threadIdentifier;
@property (readonly, copy) NSString *launchImageName;
@property (readonly, copy) NSDictionary *userInfo;
@property (readonly, copy) NSNumber *badge;
@property (readonly, copy) UNNotificationSound *sound;
@property (readonly, copy) NSArray<UNNotificationAttachment *> *attachments;
@end

@interface UNMutableNotificationContent : UNNotificationContent
@property (readwrite, copy) NSString *title;
@property (readwrite, copy) NSString *subtitle;
@property (readwrite, copy) NSString *body;
@property (readwrite, copy) NSString *categoryIdentifier;
@property (readwrite, copy) NSString *threadIdentifier;
@property (readwrite, copy) NSString *launchImageName;
@property (readwrite, copy) NSDictionary *userInfo;
@property (readwrite, copy) NSNumber *badge;
@property (readwrite, copy) UNNotificationSound *sound;
@property (readwrite, copy) NSArray<UNNotificationAttachment *> *attachments;
@end

@class UNNotificationTrigger;
@interface UNNotificationRequest : NSObject <NSCopying>
@property (readonly, copy) NSString *identifier;
@property (readonly, copy) UNNotificationContent *content;
@property (readonly, strong) UNNotificationTrigger *trigger;
+ (instancetype)requestWithIdentifier:(NSString *)identifier
                              content:(UNNotificationContent *)content
                              trigger:(UNNotificationTrigger *)trigger;
@end

@interface UNNotification : NSObject
@property (readonly, copy) NSDate *date;
@property (readonly, strong) UNNotificationRequest *request;
@end

@interface UNNotificationResponse : NSObject
@property (readonly, strong) UNNotification *notification;
@property (readonly, copy) NSString *actionIdentifier;
@end

@interface UNTextInputNotificationResponse : UNNotificationResponse
@property (readonly, copy) NSString *userText;
@end

@interface UNNotificationSettings : NSObject
@property (readonly) UNAuthorizationStatus authorizationStatus;
@property (readonly) UNNotificationSetting alertSetting;
@property (readonly) UNNotificationSetting soundSetting;
@property (readonly) UNNotificationSetting badgeSetting;
@end

@class UNUserNotificationCenter;
@protocol UNUserNotificationCenterDelegate <NSObject>
@optional
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))completionHandler;
@end

@interface UNUserNotificationCenter : NSObject
@property (weak) id<UNUserNotificationCenterDelegate> delegate;
+ (UNUserNotificationCenter *)currentNotificationCenter;
- (void)requestAuthorizationWithOptions:(UNAuthorizationOptions)options
                      completionHandler:(void (^)(BOOL granted, NSError *error))completionHandler;
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings *settings))completionHandler;
- (void)setNotificationCategories:(NSSet<UNNotificationCategory *> *)categories;
- (void)getNotificationCategoriesWithCompletionHandler:(void (^)(NSSet<UNNotificationCategory *> *categories))completionHandler;
- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(void (^)(NSError *error))completionHandler;
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray<NSString *> *)identifiers;
- (void)removeAllDeliveredNotifications;
- (void)getPendingNotificationRequestsWithCompletionHandler:(void (^)(NSArray<UNNotificationRequest *> *requests))completionHandler;
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString *> *)identifiers;
- (void)removeAllPendingNotificationRequests;
- (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray<UNNotification *> *notifications))completionHandler;
@end
