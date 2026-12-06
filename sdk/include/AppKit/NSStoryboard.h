/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSNib.h>

typedef NSString *NSStoryboardName;
typedef NSString *NSStoryboardSceneIdentifier;
typedef id _Nullable (^NSStoryboardControllerCreator)(NSCoder * _Nonnull coder);

@interface NSStoryboard : NSObject
@property(class, readonly, nullable) NSStoryboard *mainStoryboard;
+ (nonnull instancetype)storyboardWithName:(nonnull NSStoryboardName)name
                                    bundle:(nullable NSBundle *)bundle;
- (nullable id)instantiateInitialController;
- (nullable id)instantiateInitialControllerWithCreator:(nullable NSStoryboardControllerCreator)creator
    __attribute__((swift_name("mineInstantiateInitialController(creator:)")));
- (nonnull id)instantiateControllerWithIdentifier:(nonnull NSStoryboardSceneIdentifier)identifier;
- (nonnull id)instantiateControllerWithIdentifier:(nonnull NSStoryboardSceneIdentifier)identifier
                                          creator:(nullable NSStoryboardControllerCreator)creator
    __attribute__((swift_name("mineInstantiateController(identifier:creator:)")));
@end
