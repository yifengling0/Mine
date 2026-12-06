/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSAppKitConstants.h>
#import <Foundation/Foundation.h>
@class NSPasteboard, NSPasteboardItem;
typedef NSString *NSPasteboardType;
typedef NSString *NSPasteboardName;
FOUNDATION_EXPORT NSPasteboardName const NSPasteboardNameGeneral, NSPasteboardNameFind;
FOUNDATION_EXPORT NSPasteboardType const NSPasteboardTypePNG;
FOUNDATION_EXPORT NSPasteboardName const NSPasteboardNameDrag;
FOUNDATION_EXPORT NSPasteboardType const NSFilesPromisePboardType;
FOUNDATION_EXPORT NSPasteboardType const NSHTMLPboardType, NSTIFFPboardType, NSURLPboardType;
FOUNDATION_EXPORT NSPasteboardType const NSFontPboardType, NSInkTextPboardType,
    NSMultipleTextSelectionPboardType, NSPDFPboardType, NSPostScriptPboardType, NSRTFDPboardType,
    NSRTFPboardType, NSRulerPboardType, NSTabularTextPboardType, NSVCardPboardType;
typedef NSUInteger NSPasteboardReadingOptions;
enum {
    NSPasteboardReadingAsData = 0,
    NSPasteboardReadingAsString = 1 << 0,
    NSPasteboardReadingAsPropertyList = 1 << 1,
    NSPasteboardReadingAsKeyedArchive = 1 << 2,
};
typedef NSUInteger NSPasteboardWritingOptions;
@protocol NSPasteboardReading <NSObject>
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard;
- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type;
@optional
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard;
@end
@protocol NSPasteboardWriting <NSObject>
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard;
- (id)pasteboardPropertyListForType:(NSPasteboardType)type;
@optional
- (NSPasteboardWritingOptions)writingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard;
@end
@interface NSPasteboardItem : NSObject <NSPasteboardWriting>
@property(readonly, copy) NSArray<NSPasteboardType> *types;
- (NSPasteboardType)availableTypeFromArray:(NSArray<NSPasteboardType> *)types;
- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type;
- (NSData *)dataForType:(NSPasteboardType)type;
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)type;
- (NSString *)stringForType:(NSPasteboardType)type;
- (BOOL)setPropertyList:(id)value forType:(NSPasteboardType)type;
- (id)propertyListForType:(NSPasteboardType)type;
@end
@interface NSPasteboard : NSObject
+ (NSPasteboard *)generalPasteboard;
+ (NSPasteboard *)pasteboardWithName:(NSString *)name;
+ (NSPasteboard *)pasteboardWithUniqueName;
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSArray<NSString *> *types;
@property(readonly, copy) NSArray<NSPasteboardItem *> *pasteboardItems;
@property(readonly) NSInteger changeCount;
- (NSInteger)clearContents;
- (NSInteger)declareTypes:(NSArray<NSString *> *)types owner:(id)owner;
- (NSString *)availableTypeFromArray:(NSArray<NSString *> *)types;
- (BOOL)setString:(NSString *)string forType:(NSString *)type;
- (NSString *)stringForType:(NSString *)type;
- (BOOL)setData:(NSData *)data forType:(NSString *)type;
- (NSData *)dataForType:(NSString *)type;
- (BOOL)setPropertyList:(id)value forType:(NSString *)type;
- (id)propertyListForType:(NSString *)type;
- (BOOL)writeObjects:(NSArray *)objects;
- (NSArray *)readObjectsForClasses:(NSArray<Class> *)classes options:(NSDictionary *)options;
- (void)releaseGlobally;
@end
