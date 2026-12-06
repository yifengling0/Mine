/* SPDX-License-Identifier: MIT -- CoreText font metadata, character set, line bounds & NSFontCollection compat. */
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>

const CFStringRef kCTFontDescriptionNameKey = CFSTR("NSCTFontDescriptionNameKey");
const CFStringRef kCTFontDesignerNameKey = CFSTR("NSCTFontDesignerNameKey");
const CFStringRef kCTFontDesignerURLNameKey = CFSTR("NSCTFontDesignerURLNameKey");
const CFStringRef kCTFontEnabledAttribute = CFSTR("NSCTFontEnabledAttribute");
const CFStringRef kCTFontLicenseNameKey = CFSTR("NSCTFontLicenseNameKey");
const CFStringRef kCTFontLicenseURLNameKey = CFSTR("NSCTFontLicenseURLNameKey");
const CFStringRef kCTFontMacintoshEncodingsAttribute = CFSTR("NSCTFontMacintoshEncodingsAttribute");
const CFStringRef kCTFontManufacturerNameKey = CFSTR("NSCTFontManufacturerNameKey");
const CFStringRef kCTFontPostScriptCIDNameKey = CFSTR("NSCTFontPostScriptCIDNameKey");
const CFStringRef kCTFontSampleTextNameKey = CFSTR("NSCTFontSampleTextNameKey");
const CFStringRef kCTFontSubFamilyNameKey = CFSTR("NSCTFontSubFamilyNameKey");
const CFStringRef kCTFontTrademarkNameKey = CFSTR("NSCTFontTrademarkNameKey");
const CFStringRef kCTFontVariationAxisNameKey = CFSTR("NSCTFontVariationAxisNameKey");
const CFStringRef kCTFontVendorURLNameKey = CFSTR("NSCTFontVendorURLNameKey");
const CFStringRef kCTFontVersionNameKey = CFSTR("NSCTFontVersionNameKey");

CFCharacterSetRef CTFontCopyCharacterSet(CTFontRef font) {
    (void)font;
    NSMutableCharacterSet *set = [[NSMutableCharacterSet alloc] init];
    [set addCharactersInRange:NSMakeRange(0x20, 0x7E - 0x20 + 1)];
    [set addCharactersInRange:NSMakeRange(0x4E00, 0x9FFF - 0x4E00 + 1)]; /* CJK Unified Ideographs */
    return (CFCharacterSetRef)set;
}
CFArrayRef CTFontCopySupportedLanguages(CTFontRef font) {
    (void)font;
    return (CFArrayRef)[@[@"en", @"zh-Hans", @"zh-Hant", @"ja", @"ko"] retain];
}
CTFontRef CTFontCreateWithFontDescriptorAndOptions(CTFontDescriptorRef desc, CGFloat size,
                                                   const CGAffineTransform *matrix, CFOptionFlags options) {
    (void)options;
    return CTFontCreateWithFontDescriptor(desc, size, matrix);
}
CFTypeRef CTFontDescriptorCopyLocalizedAttribute(CTFontDescriptorRef desc, CFStringRef attr, CFStringRef *language) {
    if (language) *language = CFSTR("en");
    return CTFontDescriptorCopyAttribute(desc, attr);
}
CFIndex CTFontGetGlyphCount(CTFontRef font) {
    (void)font;
    return 65535;
}
CFStringEncoding CTFontGetStringEncoding(CTFontRef font) {
    (void)font;
    return kCFStringEncodingUTF8;
}
CFArrayRef CTFontManagerCopyAvailablePostScriptNames(void) {
    CFArrayRef families = CTFontManagerCopyAvailableFontFamilyNames();
    return families ? families : (CFArrayRef)[[NSArray alloc] init];
}
Boolean CTFontManagerRegisterGraphicsFont(CGFontRef font, CFErrorRef *error) {
    (void)font;
    if (error) *error = NULL;
    return 1;
}
Boolean CTFontManagerUnregisterGraphicsFont(CGFontRef font, CFErrorRef *error) {
    (void)font;
    if (error) *error = NULL;
    return 1;
}
CGRect CTLineGetBoundsWithOptions(CTLineRef line, CFOptionFlags options) {
    (void)options;
    if (!line) return CGRectZero;
    CGFloat ascent = 0, descent = 0, leading = 0;
    double width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
    return CGRectMake(0.0, -descent, (CGFloat)width, ascent + descent);
}

@interface NSFontCollection : NSObject <NSCopying> {
    NSArray *_descriptors;
}
+ (NSFontCollection *)fontCollectionWithAllAvailableDescriptors;
+ (NSFontCollection *)fontCollectionWithDescriptors:(NSArray *)queryDescriptors;
+ (NSFontCollection *)fontCollectionWithName:(NSString *)name;
+ (NSArray *)allFontCollectionNames;
- (NSArray *)matchingDescriptors;
- (NSArray *)matchingDescriptorsWithOptions:(NSDictionary *)options;
@end
@implementation NSFontCollection
+ (NSFontCollection *)fontCollectionWithAllAvailableDescriptors { return [[[self alloc] init] autorelease]; }
+ (NSFontCollection *)fontCollectionWithDescriptors:(NSArray *)d {
    NSFontCollection *fc = [[[self alloc] init] autorelease];
    fc->_descriptors = [d copy];
    return fc;
}
+ (NSFontCollection *)fontCollectionWithName:(NSString *)name { (void)name; return [[[self alloc] init] autorelease]; }
+ (NSArray *)allFontCollectionNames { return @[]; }
- (NSArray *)matchingDescriptors { return _descriptors ?: @[]; }
- (NSArray *)matchingDescriptorsWithOptions:(NSDictionary *)o { (void)o; return [self matchingDescriptors]; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_descriptors release]; [super dealloc]; }
@end
