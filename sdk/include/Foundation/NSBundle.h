/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFileManager.h>
#import <Foundation/NSNotification.h>
FOUNDATION_EXPORT NSNotificationName const NSBundleDidLoadNotification;
@interface NSBundle : NSObject
+ (NSBundle *)mainBundle;
+ (NSBundle *)bundleForClass:(Class)cls;
+ (instancetype)bundleWithPath:(NSString *)path;
+ (instancetype)bundleWithURL:(NSURL *)url;
+ (NSBundle *)bundleWithIdentifier:(NSString *)identifier;
+ (NSArray<NSBundle *> *)allBundles;
+ (NSArray<NSBundle *> *)allFrameworks;
- (instancetype)initWithPath:(NSString *)path;
- (instancetype)initWithURL:(NSURL *)url;
@property(readonly, copy) NSString *bundlePath, *resourcePath, *executablePath,
    *privateFrameworksPath, *sharedFrameworksPath, *sharedSupportPath, *builtInPlugInsPath, *bundleIdentifier, *developmentLocalization;
@property(readonly, copy) NSURL *bundleURL, *resourceURL, *executableURL, *privateFrameworksURL, *sharedFrameworksURL,
    *sharedSupportURL, *builtInPlugInsURL;
/* Nil if the bundle has no receipt file. */
@property(readonly, copy) NSURL *appStoreReceiptURL;
@property(readonly, copy) NSDictionary *infoDictionary, *localizedInfoDictionary;
@property(readonly, copy) NSArray<NSString *> *localizations, *preferredLocalizations;
+ (NSArray<NSString *> *)preferredLocalizationsFromArray:(NSArray<NSString *> *)localizations;
+ (NSArray<NSString *> *)preferredLocalizationsFromArray:(NSArray<NSString *> *)localizations
                                          forPreferences:(NSArray<NSString *> *)preferences;
- (id)objectForInfoDictionaryKey:(NSString *)key;
- (NSString *)pathForAuxiliaryExecutable:(NSString *)executable;
- (NSURL *)URLForAuxiliaryExecutable:(NSString *)executable;
+ (NSArray<NSString *> *)pathsForResourcesOfType:(NSString *)extension inDirectory:(NSString *)bundlePath;
+ (NSString *)pathForResource:(NSString *)name ofType:(NSString *)extension inDirectory:(NSString *)bundlePath;
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)extension;
- (NSString *)pathForResource:(NSString *)name
                       ofType:(NSString *)extension
                  inDirectory:(NSString *)subdirectory;
- (NSString *)pathForResource:(NSString *)name
                       ofType:(NSString *)extension
                  inDirectory:(NSString *)subdirectory
              forLocalization:(NSString *)localization;
- (NSArray<NSString *> *)pathsForResourcesOfType:(NSString *)extension
                                     inDirectory:(NSString *)directory;
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)extension;
- (NSURL *)URLForResource:(NSString *)name
            withExtension:(NSString *)extension
             subdirectory:(NSString *)directory;
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table;
- (NSString *)localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table
                      localizations:(NSArray<NSString *> *)localizations;
@property(readonly, getter=isLoaded) BOOL loaded;
- (BOOL)load;
- (BOOL)loadAndReturnError:(NSError **)error;
- (Class)classNamed:(NSString *)name;
@property(readonly) Class principalClass;
@end
#define NSLocalizedString(key, comment)                                                            \
    [[NSBundle mainBundle] localizedStringForKey:(key) value:@"" table:nil]
#define NSLocalizedStringFromTable(key, table, comment)                                            \
    [[NSBundle mainBundle] localizedStringForKey:(key) value:@"" table:(table)]
#define NSLocalizedStringFromTableInBundle(key, table, bundle, comment)                            \
    [(bundle) localizedStringForKey:(key) value:@"" table:(table)]
