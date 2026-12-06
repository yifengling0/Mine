/* SPDX-License-Identifier: MIT -- private shared keyed-decoding SPI for Mine AppKit. */
#pragma once
#import <Foundation/NSKeyedArchiver.h>
@interface NSKeyedUnarchiver (MineArchive)
@property(readonly) NSDictionary *mineTopRecord;
@property(readonly) NSArray *mineRecords;
@property(readonly) NSArray *mineDecodedObjects;
- (NSUInteger)mineReferenceIndex:(id)value;
- (NSString *)mineClassNameForRecord:(id)record;
- (void)mineSubstitute:(id)object atReference:(id)reference;
- (void)mineUseClass:(Class)cls atIndex:(NSUInteger)index plainInit:(BOOL)plain;
- (void)mineUseCreator:(id (^)(NSCoder *))creator atIndex:(NSUInteger)index;
- (id)mineDecodeReference:(id)reference;
@end
