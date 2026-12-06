/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSColor;
typedef NSString *NSColorListName;
typedef NSString *NSColorName;
FOUNDATION_EXPORT NSNotificationName const NSColorListDidChangeNotification;

@interface NSColorList : NSObject <NSSecureCoding>
@property(class, readonly, copy) NSArray<NSColorList *> *availableColorLists;
+ (instancetype)colorListNamed:(NSColorListName)name;
- (instancetype)initWithName:(NSColorListName)name;
- (instancetype)initWithName:(NSColorListName)name fromFile:(NSString *)path;
@property(readonly, copy) NSColorListName name;
@property(readonly, copy) NSArray<NSColorName> *allKeys;
@property(getter=isEditable, readonly) BOOL editable;
- (void)setColor:(NSColor *)color forKey:(NSColorName)key;
- (void)insertColor:(NSColor *)color key:(NSColorName)key atIndex:(NSUInteger)index;
- (void)removeColorWithKey:(NSColorName)key;
- (NSColor *)colorWithKey:(NSColorName)key;
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error;
- (BOOL)writeToFile:(NSString *)path;
- (void)removeFile;
@end
