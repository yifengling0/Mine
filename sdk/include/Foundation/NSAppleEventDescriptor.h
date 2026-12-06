/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#include <stdint.h>
#include <sys/types.h>
@class NSError, NSURL, NSDate;
struct AEDesc;
typedef uint32_t OSType, DescType, AEKeyword, AEEventClass, AEEventID;
typedef int16_t AEReturnID;
typedef int32_t AETransactionID;
typedef uint8_t Boolean;
typedef NSUInteger NSAppleEventSendOptions;
enum {
    NSAppleEventSendNoReply = 1,
    NSAppleEventSendQueueReply = 2,
    NSAppleEventSendWaitForReply = 3,
    NSAppleEventSendNeverInteract = 0x10,
    NSAppleEventSendCanInteract = 0x20,
    NSAppleEventSendAlwaysInteract = 0x30,
    NSAppleEventSendCanSwitchLayer = 0x40,
    NSAppleEventSendDontRecord = 0x1000,
    NSAppleEventSendDontExecute = 0x2000,
    NSAppleEventSendDontAnnotate = 0x10000,
    NSAppleEventSendDefaultOptions = 0x23
};
enum {
    typeNull = 'null',
    typeBoolean = 'bool',
    typeTrue = 'true',
    typeFalse = 'fals',
    typeSInt16 = 'shor',
    typeSInt32 = 'long',
    typeUInt32 = 'magn',
    typeSInt64 = 'comp',
    typeIEEE32BitFloatingPoint = 'sing',
    typeIEEE64BitFloatingPoint = 'doub',
    typeType = 'type',
    typeEnumerated = 'enum',
    typeUnicodeText = 'utxt',
    typeUTF8Text = 'utf8',
    typeAEList = 'list',
    typeAERecord = 'reco',
    typeAppleEvent = 'aevt',
    typeKernelProcessID = 'kpid',
    typeWildCard = '****',
    typeApplicationBundleID = 'bund',
    keyDirectObject = '----',
    keyAddressAttr = 'addr',
    keyEventClassAttr = 'evcl',
    keyEventIDAttr = 'evid',
    keyReturnIDAttr = 'rtid',
    keyTransactionIDAttr = 'tran',
    kCoreEventClass = 'aevt',
    kAEAnswer = 'ansr',
    kAutoGenerateReturnID = -1,
    kAnyTransactionID = 0
};
@interface NSAppleEventDescriptor : NSObject <NSCopying>
@property(readonly) const struct AEDesc *aeDesc;
+ (NSAppleEventDescriptor *)nullDescriptor;
+ (NSAppleEventDescriptor *)listDescriptor;
+ (NSAppleEventDescriptor *)recordDescriptor;
+ (NSAppleEventDescriptor *)currentProcessDescriptor;
+ (NSAppleEventDescriptor *)descriptorWithProcessIdentifier:(pid_t)pid;
+ (NSAppleEventDescriptor *)descriptorWithBundleIdentifier:(NSString *)identifier;
+ (NSAppleEventDescriptor *)descriptorWithFileURL:(NSURL *)fileURL;
+ (NSAppleEventDescriptor *)descriptorWithApplicationURL:(NSURL *)applicationURL;
+ (NSAppleEventDescriptor *)descriptorWithDate:(NSDate *)date;
+ (NSAppleEventDescriptor *)descriptorWithDescriptorType:(DescType)type
                                                   bytes:(const void *)bytes
                                                  length:(NSUInteger)count;
+ (NSAppleEventDescriptor *)descriptorWithDescriptorType:(DescType)type data:(NSData *)data;
+ (NSAppleEventDescriptor *)descriptorWithBoolean:(Boolean)value;
+ (NSAppleEventDescriptor *)descriptorWithInt32:(int32_t)value;
+ (NSAppleEventDescriptor *)descriptorWithDouble:(double)value;
+ (NSAppleEventDescriptor *)descriptorWithString:(NSString *)value;
+ (NSAppleEventDescriptor *)descriptorWithTypeCode:(OSType)value;
+ (NSAppleEventDescriptor *)descriptorWithEnumCode:(OSType)value;
+ (NSAppleEventDescriptor *)appleEventWithEventClass:(AEEventClass)eventClass
                                             eventID:(AEEventID)eventID
                                    targetDescriptor:(NSAppleEventDescriptor *)target
                                            returnID:(AEReturnID)returnID
                                       transactionID:(AETransactionID)transactionID;
- (instancetype)initWithDescriptorType:(DescType)type
                                 bytes:(const void *)bytes
                                length:(NSUInteger)count;
- (instancetype)initWithDescriptorType:(DescType)type data:(NSData *)data;
- (instancetype)initListDescriptor;
- (instancetype)initRecordDescriptor;
- (instancetype)initWithEventClass:(AEEventClass)eventClass
                           eventID:(AEEventID)eventID
                  targetDescriptor:(NSAppleEventDescriptor *)target
                          returnID:(AEReturnID)returnID
                     transactionID:(AETransactionID)transactionID;
@property(readonly) DescType descriptorType;
@property(readonly, copy) NSData *data;
@property(readonly, copy) NSString *stringValue;
@property(readonly) int32_t int32Value;
@property(readonly) double doubleValue;
@property(readonly) Boolean booleanValue;
@property(readonly, copy) NSURL *fileURLValue;
@property(readonly, copy) NSDate *dateValue;
@property(readonly) OSType typeCodeValue, enumCodeValue;
@property(readonly) AEEventClass eventClass;
@property(readonly) AEEventID eventID;
@property(readonly) AEReturnID returnID;
@property(readonly) AETransactionID transactionID;
@property(readonly) BOOL isRecordDescriptor;
@property(readonly) NSInteger numberOfItems;
- (NSAppleEventDescriptor *)descriptorAtIndex:(NSInteger)index;
- (AEKeyword)keywordForDescriptorAtIndex:(NSInteger)index;
- (void)insertDescriptor:(NSAppleEventDescriptor *)descriptor atIndex:(NSInteger)index;
- (void)removeDescriptorAtIndex:(NSInteger)index;
- (NSAppleEventDescriptor *)descriptorForKeyword:(AEKeyword)keyword;
- (void)setDescriptor:(NSAppleEventDescriptor *)descriptor forKeyword:(AEKeyword)keyword;
- (void)removeDescriptorWithKeyword:(AEKeyword)keyword;
- (NSAppleEventDescriptor *)paramDescriptorForKeyword:(AEKeyword)keyword;
- (void)setParamDescriptor:(NSAppleEventDescriptor *)descriptor forKeyword:(AEKeyword)keyword;
- (void)removeParamDescriptorWithKeyword:(AEKeyword)keyword;
- (NSAppleEventDescriptor *)attributeDescriptorForKeyword:(AEKeyword)keyword;
- (void)setAttributeDescriptor:(NSAppleEventDescriptor *)descriptor forKeyword:(AEKeyword)keyword;
- (NSAppleEventDescriptor *)coerceToDescriptorType:(DescType)type;
- (NSAppleEventDescriptor *)sendEventWithOptions:(NSAppleEventSendOptions)options
                                         timeout:(NSTimeInterval)timeout
                                           error:(NSError **)error;
@end
