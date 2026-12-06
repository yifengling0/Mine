/* SPDX-License-Identifier: MIT -- immutable resource metadata, never a global format-key map. */
#pragma once
#import <Foundation/NSBundle.h>
@interface NSBundle (MineLocalization)
- (NSString *)mineLocalizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table;
- (NSString *)mineLocalizedStringForKey:(NSString *)key rulesPath:(NSString *)rulesPath stringsPath:(NSString *)stringsPath;
@end
FOUNDATION_EXPORT NSDictionary *mineLocalizedFormatRules(NSString *format);
FOUNDATION_EXPORT NSString *mineLocalizedPluralCategory(NSString *format,double number);
