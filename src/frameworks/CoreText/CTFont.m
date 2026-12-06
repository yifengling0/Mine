/* SPDX-License-Identifier: MIT -- Mine font objects backed by real native FT/HB data. */
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import <mine/font_abi.h>
#import <mine/font_data_abi.h>
#import <mine/font_registration_abi.h>
#import "MineCoreTextInternal.h"
#import "../CoreGraphics/MineFontInternal.h"
#import "../CoreGraphics/MineContextInternal.h"
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <mine/font_weights.h>
#include "SFNTNames.h"

/* Public data identities; facts in third_party/coretext-public-keys.lock.json. */
const CFStringRef kCTFontWidthTrait=(CFStringRef)@"NSCTFontWidthTrait";
const CFStringRef kCTFontFormatAttribute=(CFStringRef)@"NSCTFontFormatAttribute";
const CFStringRef kCTFontVariationAxisDefaultValueKey=(CFStringRef)@"NSCTVariationAxisDefaultValue";
const CFStringRef kCTFontVariationAxisIdentifierKey=(CFStringRef)@"NSCTVariationAxisIdentifier";
const CFStringRef kCTFontFamilyNameKey=(CFStringRef)@"CTFontFamilyName";
const CFStringRef kCTFontVariationAxisMaximumValueKey=(CFStringRef)@"NSCTVariationAxisMaximumValue";
const CFStringRef kCTFontVariationAxisMinimumValueKey=(CFStringRef)@"NSCTVariationAxisMinimumValue";
const CFStringRef kCTLanguageAttributeName=(CFStringRef)@"CTLanguageAttributeName";
const CFStringRef kCTFontOpenTypeFeatureValue=(CFStringRef)@"CTFeatureOpenTypeValue";
const CFStringRef kCTFontOpenTypeFeatureTag=(CFStringRef)@"CTFeatureOpenTypeTag";
const CFStringRef kCTFontCharacterSetAttribute=(CFStringRef)@"CTFontCharacterSet";
const CFStringRef kCTFontCollectionRemoveDuplicatesOption=(CFStringRef)@"CTFontCollectionRemoveDuplicates";
const CFStringRef kCTFontAttributeName=(CFStringRef)@"NSFont";
const CFStringRef kCTFontCascadeListAttribute=(CFStringRef)@"CTFontCascadeList";
const CFStringRef kCTFontDisplayNameAttribute=(CFStringRef)@"CTFontDisplayName";
const CFStringRef kCTFontFamilyNameAttribute=(CFStringRef)@"CTFontFamilyName";
const CFStringRef kCTFontFeatureSelectorIdentifierKey=(CFStringRef)@"CTFeatureSelectorIdentifier";
const CFStringRef kCTFontFeatureSettingsAttribute=(CFStringRef)@"CTFontFeatureSettings";
const CFStringRef kCTFontFeatureTypeIdentifierKey=(CFStringRef)@"CTFeatureTypeIdentifier";
const CFStringRef kCTFontFeatureTypeNameKey=CFSTR("CTFeatureTypeName");
const CFStringRef kCTFontFeatureTypeSelectorsKey=CFSTR("CTFeatureTypeSelectors");
const CFStringRef kCTFontFeatureSelectorNameKey=CFSTR("CTFeatureSelectorName");
const CFStringRef kCTFontFeatureTypeExclusiveKey=CFSTR("CTFeatureTypeExclusive");
const CFStringRef kCTFontFeatureSelectorDefaultKey=CFSTR("CTFeatureSelectorDefault");
const CFStringRef kCTFontFeatureSelectorSettingKey=CFSTR("CTFeatureSelectorSetting");
const CFStringRef kCTFontNameAttribute=(CFStringRef)@"CTFontName";
const CFStringRef kCTFontPostScriptNameKey=(CFStringRef)@"CTFontPostScriptName";
const CFStringRef kCTFontManagerErrorDomain=(CFStringRef)@"com.apple.CoreText.CTFontManagerErrorDomain";
const CFStringRef kCTFontManagerErrorFontURLsKey=CFSTR("CTFontManagerErrorFontURLs");
const CFStringRef kCTFontCopyrightNameKey=(CFStringRef)@"CTFontCopyrightName";
const CFStringRef kCTFontUniqueNameKey=(CFStringRef)@"CTFontUniqueName";
const CFStringRef kCTFontFullNameKey=(CFStringRef)@"CTFontFullName";
const CFStringRef kCTFontStyleNameKey=(CFStringRef)@"CTFontSubFamilyName";
const CFStringRef kCTFontStyleNameAttribute=(CFStringRef)@"CTFontStyleName";
const CFStringRef kCTFontSizeAttribute=(CFStringRef)@"CTFontSize";
const CFStringRef kCTFontLanguagesAttribute=(CFStringRef)@"CTFontLanguages";
const CFStringRef kCTFontSymbolicTrait=(CFStringRef)@"CTFontSymbolicTrait";
const CFStringRef kCTFontSlantTrait=(CFStringRef)@"CTFontSlant";
const CFStringRef kCTFontTraitsAttribute=(CFStringRef)@"CTFontTraits";
const CFStringRef kCTFontURLAttribute=(CFStringRef)@"CTFontURL";
const CFStringRef kCTFontVariationAttribute=(CFStringRef)@"CTFontVariation";
const CFStringRef kCTFontVariationAxesAttribute=CFSTR("CTFontVariationAxes");
const CFStringRef kCTFontWeightTrait=(CFStringRef)@"CTFontWeight";
const CFStringRef kCTForegroundColorAttributeName=(CFStringRef)@"CTForegroundColor";
const CFStringRef kCTForegroundColorFromContextAttributeName=CFSTR("CTForegroundColorFromContext");
const CFStringRef kCTStrokeColorAttributeName=CFSTR("NSStrokeColor");
const CFStringRef kCTStrokeWidthAttributeName=CFSTR("NSStrokeWidth");
const CFStringRef kCTParagraphStyleAttributeName=CFSTR("NSParagraphStyle");
const CFStringRef kCTKernAttributeName=(CFStringRef)@"NSKern";
const CFStringRef kCTLigatureAttributeName=(CFStringRef)@"NSLigature";
const CFStringRef kCTTypesetterOptionForcedEmbeddingLevel=(CFStringRef)@"CTTypesetterForcedEmbeddingLevel";
const CFStringRef kCTVerticalFormsAttributeName=(CFStringRef)@"CTVerticalForms";

@interface MineCTDescriptor : NSObject {
@public NSDictionary *attributes;CGFloat points;int64_t index;BOOL hasIndex;
    NSCharacterSet *characterSet;uint64_t coverageSource;
}
@end
@implementation MineCTDescriptor
- (void)dealloc {[attributes release];[characterSet release];if(coverageSource)mine_font_close(coverageSource);[super dealloc];}
@end
@interface MineCTCollection : NSObject {@public NSArray *queries;BOOL removeDuplicates;}
@end
@implementation MineCTCollection
- (void)dealloc {[queries release];[super dealloc];}
@end
@interface MineCTFont : NSObject {
@public uint64_t native;CGFloat points;CGAffineTransform matrix;CGFontRef graphics,graphicsOwner;
    MineCTDescriptor *descriptor;struct mine_font_face_info info;
}
@end
@implementation MineCTFont
- (void)dealloc {if(native)mine_font_close(native);if(graphics)CGFontRelease(graphics);if(graphicsOwner)CGFontRelease(graphicsOwner);[descriptor release];[super dealloc];}
@end
@interface NSObject (MineAppKitFonts)
- (CTFontDescriptorRef)mineCoreTextDescriptor;
- (CTFontRef)mineCoreTextFont;
@end
static MineCTDescriptor *descriptorObject(CTFontDescriptorRef f) {
    id value = (id)f;
    if (![value isKindOfClass:MineCTDescriptor.class] && [value respondsToSelector:@selector(mineCoreTextDescriptor)])
        value = (id)[value mineCoreTextDescriptor];
    return [value isKindOfClass:MineCTDescriptor.class] ? value : nil;
}
static MineCTFont *fontObject(CTFontRef f) {
    id value = (id)f;
    if (![value isKindOfClass:MineCTFont.class] && [value respondsToSelector:@selector(mineCoreTextFont)])
        value = (id)[value mineCoreTextFont];
    return [value isKindOfClass:MineCTFont.class] ? value : nil;
}
CFTypeID CTFontGetTypeID(void) { return (CFTypeID)MineCTFont.class; }
CFTypeID CTFontDescriptorGetTypeID(void) { return (CFTypeID)MineCTDescriptor.class; }
static double ctMin(double a,double b) {return a<b?a:b;}
static double ctMax(double a,double b) {return a>b?a:b;}
static BOOL realString(id value) {return [value isKindOfClass:NSString.class];}
static BOOL finiteMatrix(const CGAffineTransform *m) {return !m||(isfinite(m->a)&&isfinite(m->b)&&isfinite(m->c)&&isfinite(m->d)&&isfinite(m->tx)&&isfinite(m->ty));}
static NSString *nativeString(uint64_t font,uint32_t slot,uint32_t key) {
    int64_t n=mine_font_face_string(font,slot,key,NULL,0);if(n<=0||n>SIZE_MAX)return nil;
    char *buffer=malloc((size_t)n);if(!buffer)return nil;
    NSString *value=nil;if(mine_font_face_string(font,slot,key,buffer,n)==n)value=[[[NSString alloc] initWithUTF8String:buffer] autorelease];
    free(buffer);return value;
}
static NSString *catalogString(uint64_t catalog,uint32_t index,uint32_t key) {
    int64_t n=mine_font_catalog_string(catalog,index,key,NULL,0);if(n<=0||n>SIZE_MAX)return nil;
    char *buffer=malloc((size_t)n);if(!buffer)return nil;
    NSString *value=nil;if(mine_font_catalog_string(catalog,index,key,buffer,n)==n)value=[[[NSString alloc] initWithUTF8String:buffer] autorelease];
    free(buffer);return value;
}
static BOOL fixedPitchFromFace(uint64_t native,BOOL *fixed) {
    int64_t length=mine_font_copy_table(native,0x706f7374,NULL,0);if(length<16||length>SIZE_MAX)return NO;
    uint8_t *bytes=malloc((size_t)length);if(!bytes)return NO;
    BOOL valid=mine_font_copy_table(native,0x706f7374,bytes,length)==length;
    if(valid)*fixed=mineName32(bytes+12)!=0;free(bytes);return valid;
}
static NSDictionary *traitsWithFixedPitch(NSDictionary *traits,BOOL fixed){
    NSMutableDictionary *result=[NSMutableDictionary dictionaryWithDictionary:traits];
    uint32_t value=[[traits objectForKey:(id)kCTFontSymbolicTrait] unsignedIntValue];
    value=(value&~kCTFontMonoSpaceTrait)|(fixed?kCTFontMonoSpaceTrait:0);result[(id)kCTFontSymbolicTrait]=@(value);return result;
}
static NSDictionary *typedAttributes(CFDictionaryRef input) {
    if(!input)return @{};
    if(![(id)input isKindOfClass:NSDictionary.class])return nil;
    CFIndex n=CFDictionaryGetCount(input);if(n<0||(uint64_t)n>SIZE_MAX/sizeof(void *))return nil;
    const void **keys=n?malloc((size_t)n*sizeof(void *)):NULL,**values=n?malloc((size_t)n*sizeof(void *)):NULL;
    if(n&&(!keys||!values)){free(keys);free(values);return nil;}
    NSMutableDictionary *result=[NSMutableDictionary dictionaryWithCapacity:(NSUInteger)n];
    @try {CFDictionaryGetKeysAndValues(input,keys,values);for(CFIndex i=0;i<n;i++){if(!keys[i]||!values[i])return nil;[result setObject:(id)values[i] forKey:(id)keys[i]];}}
    @finally {free(keys);free(values);}
    return result;
}
static id frozenValue(id value) {
    if([value isKindOfClass:NSCharacterSet.class])return [[value copy] autorelease];
    if([value isKindOfClass:NSArray.class]) {NSMutableArray *copy=[NSMutableArray arrayWithCapacity:[value count]];for(id item in value)[copy addObject:frozenValue(item)];return [[copy copy] autorelease];}
    if([value isKindOfClass:NSDictionary.class]) {NSMutableDictionary *copy=[NSMutableDictionary dictionaryWithCapacity:[value count]];for(id key in value)[copy setObject:frozenValue([value objectForKey:key]) forKey:key];return [[copy copy] autorelease];}
    return value;
}
static MineCTDescriptor *newDescriptor(NSDictionary *attrs,CGFloat points,int64_t index,BOOL hasIndex) {
    if(!attrs||!isfinite(points)||points<0)return nil;
    MineCTDescriptor *d=[MineCTDescriptor new];d->attributes=[frozenValue(attrs) retain];d->points=points;d->index=index;d->hasIndex=hasIndex;return d;
}
static double descriptorDistance(MineCTDescriptor *, MineCTDescriptor *);
static NSMutableDictionary *identityAttributes(NSString *file,NSString *family,NSString *display,NSString *name,NSString *style,double weight,double slant,uint32_t traits) {
    NSMutableDictionary *attrs=[NSMutableDictionary dictionary];
    if(file.length)[attrs setObject:[NSURL fileURLWithPath:file] forKey:(id)kCTFontURLAttribute];
    if(family)[attrs setObject:family forKey:(id)kCTFontFamilyNameAttribute];
    if(display)[attrs setObject:display forKey:(id)kCTFontDisplayNameAttribute];
    if(name)[attrs setObject:name forKey:(id)kCTFontNameAttribute];
    if(style)[attrs setObject:style forKey:(id)kCTFontStyleNameAttribute];
    [attrs setObject:@{(id)kCTFontWeightTrait:@(weight),(id)kCTFontSlantTrait:@(slant),(id)kCTFontSymbolicTrait:@((traits&MINE_FONT_ITALIC?kCTFontItalicTrait:0)|(traits&MINE_FONT_BOLD?kCTFontBoldTrait:0))} forKey:(id)kCTFontTraitsAttribute];
    return attrs;
}
static MineCTDescriptor *descriptorFromCatalog(uint64_t catalog,uint32_t row) {
    struct mine_font_descriptor_info info;if(mine_font_catalog_info(catalog,row,&info))return nil;
    return newDescriptor(identityAttributes(catalogString(catalog,row,0),catalogString(catalog,row,1),catalogString(catalog,row,2),catalogString(catalog,row,3),catalogString(catalog,row,MINE_FONT_STRING_STYLE),info.weight,info.slant,info.traits),0,info.face_index,YES);
}
static BOOL equalName(NSString *a,NSString *b) {return realString(a)&&realString(b)&&[a caseInsensitiveCompare:b]==NSOrderedSame;}
static uint64_t catalogForDescriptor(MineCTDescriptor *d) {
    NSURL *url=[d->attributes objectForKey:(id)kCTFontURLAttribute];
    if([url isKindOfClass:NSURL.class]&&url.isFileURL)return mine_font_catalog_create(MINE_FONT_CATALOG_FILE,url.path.UTF8String);
    NSString *name=[d->attributes objectForKey:(id)kCTFontNameAttribute];
    if(realString(name)) {
        const uint32_t kinds[]={MINE_FONT_CATALOG_POSTSCRIPT_NAME,MINE_FONT_CATALOG_DISPLAY_NAME,MINE_FONT_CATALOG_FAMILY};
        for(unsigned i=0;i<3;i++){uint64_t h=mine_font_catalog_create(kinds[i],name.UTF8String);if(h&&mine_font_catalog_count(h)>0)return h;if(h)mine_font_catalog_destroy(h);}
        return mine_font_catalog_create(MINE_FONT_CATALOG_POSTSCRIPT_NAME,name.UTF8String);
    }
    name=[d->attributes objectForKey:(id)kCTFontFamilyNameAttribute];if(realString(name))return mine_font_catalog_create(MINE_FONT_CATALOG_FAMILY,name.UTF8String);
    name=[d->attributes objectForKey:(id)kCTFontDisplayNameAttribute];if(realString(name))return mine_font_catalog_create(MINE_FONT_CATALOG_DISPLAY_NAME,name.UTF8String);
    return mine_font_catalog_create(MINE_FONT_CATALOG_ALL,NULL);
}
static BOOL matchesDescriptor(MineCTDescriptor *query,MineCTDescriptor *found) {
    if(query->hasIndex&&query->index!=found->index)return NO;
    const CFStringRef keys[]={kCTFontFamilyNameAttribute,kCTFontDisplayNameAttribute,kCTFontStyleNameAttribute};
    for(unsigned i=0;i<3;i++){id wanted=[query->attributes objectForKey:(id)keys[i]];if(wanted&&!equalName(wanted,[found->attributes objectForKey:(id)keys[i]]))return NO;}
    NSDictionary *wanted=[query->attributes objectForKey:(id)kCTFontTraitsAttribute],*actual=[found->attributes objectForKey:(id)kCTFontTraitsAttribute];
    if(wanted&&![wanted isKindOfClass:NSDictionary.class])return NO;
    id value=[wanted objectForKey:(id)kCTFontSlantTrait];
    if(value&&(([value doubleValue]>.03)!=([[actual objectForKey:(id)kCTFontSlantTrait] doubleValue]>.03)))return NO;
    value=[wanted objectForKey:(id)kCTFontWeightTrait];
    if(value&&(![value isKindOfClass:NSNumber.class]||!isfinite([value doubleValue])))return NO;
    return YES;
}
static uint64_t openDescriptorFile(MineCTDescriptor *descriptor,CGFloat points) {
    NSURL *url=descriptor->attributes[(id)kCTFontURLAttribute];
    if(!descriptor->hasIndex || ![url isKindOfClass:NSURL.class] || !url.isFileURL)return 0;
    return mine_font_open_file(url.path.UTF8String,descriptor->index,points);
}
static MineCTDescriptor *resolvedDescriptor(MineCTDescriptor *query) {
    if(!query)return nil;uint64_t h=catalogForDescriptor(query);if(!h)return nil;
    MineCTDescriptor *chosen=nil;double best=INFINITY;
    @try {int n=mine_font_catalog_count(h);for(int i=0;i<n;i++) {
        MineCTDescriptor *d=descriptorFromCatalog(h,i);if(!d)continue;
        if(matchesDescriptor(query,d)) {
            double score=descriptorDistance(query,d);
            if(score<best){[chosen release];chosen=d;d=nil;best=score;}
        }[d release];
    }} @finally {mine_font_catalog_destroy(h);}
    return [chosen autorelease];
}
CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef attrs) {
    @autoreleasepool {if(!attrs)return NULL;return (CTFontDescriptorRef)newDescriptor(typedAttributes(attrs),0,0,NO);}
}
CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef name,CGFloat points) {
    @autoreleasepool {return !realString((id)name)?NULL:(CTFontDescriptorRef)newDescriptor(@{(id)kCTFontNameAttribute:(id)name},points,0,NO);}
}
CTFontDescriptorRef CTFontDescriptorCreateCopyWithAttributes(CTFontDescriptorRef ref, CFDictionaryRef changes) {
    @autoreleasepool {
        MineCTDescriptor *source = descriptorObject(ref);
        NSDictionary *updates = typedAttributes(changes);
        if (!source || !updates) return NULL;
        const CFStringRef keys[] = {kCTFontNameAttribute, kCTFontURLAttribute, kCTFontFamilyNameAttribute,
            kCTFontStyleNameAttribute, kCTFontDisplayNameAttribute};
        BOOL same = YES;
        for (size_t i = 0; i < sizeof(keys) / sizeof(*keys); ++i) {
            id next = updates[(id)keys[i]];
            if (next && ![next isEqual:source->attributes[(id)keys[i]]]) { same = NO; break; }
        }
        NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithDictionary:source->attributes];
        [attributes addEntriesFromDictionary:updates];
        CGFloat points = source->points;
        id size = updates[(id)kCTFontSizeAttribute];
        if (size) {
            if (![size isKindOfClass:NSNumber.class]) return NULL;
            points = [size doubleValue];
        }
        MineCTDescriptor *copy = newDescriptor(attributes, points, source->index, same && source->hasIndex);
        if (copy && same && source->coverageSource) {
            copy->coverageSource = mine_font_copy_face(source->coverageSource, 0, 0);
            if (!copy->coverageSource) { [copy release]; return NULL; }
        }
        return (CTFontDescriptorRef)copy;
    }
}

static BOOL sameFeatureSetting(unsigned kind,unsigned old,unsigned next) {
    if (kind==1) return (old & ~1u)==(next & ~1u);
    if (kind==35 && old && next) return (old & ~1u)==(next & ~1u);
    return YES;
}
CTFontDescriptorRef CTFontDescriptorCreateCopyWithFeature(CTFontDescriptorRef ref,CFNumberRef type,CFNumberRef selector) {
    if (!descriptorObject(ref) || ![(id)type isKindOfClass:NSNumber.class] || ![(id)selector isKindOfClass:NSNumber.class]) return NULL;
    double kind=[(NSNumber *)type doubleValue], value=[(NSNumber *)selector doubleValue];
    if (!isfinite(kind) || !isfinite(value) || kind<0 || value<0 || kind>UINT16_MAX || value>UINT16_MAX ||
        kind!=floor(kind) || value!=floor(value)) return NULL;
    @autoreleasepool {
        id previous=descriptorObject(ref)->attributes[(id)kCTFontFeatureSettingsAttribute];
        NSMutableArray *settings=[NSMutableArray array];
        if ([previous isKindOfClass:NSArray.class]) {
            for (NSDictionary *entry in previous) {
                if (![entry isKindOfClass:NSDictionary.class]) continue;
                NSNumber *entryType=entry[(id)kCTFontFeatureTypeIdentifierKey];
                NSNumber *entrySelector=entry[(id)kCTFontFeatureSelectorIdentifierKey];
                if ([entryType isEqual:(id)type] && entrySelector && sameFeatureSetting((unsigned)kind,[entrySelector unsignedIntValue],(unsigned)value))
                    continue;
                [settings addObject:entry];
            }
        }
        [settings addObject:@{(id)kCTFontFeatureTypeIdentifierKey:(id)type,
                              (id)kCTFontFeatureSelectorIdentifierKey:(id)selector}];
        return CTFontDescriptorCreateCopyWithAttributes(ref,(CFDictionaryRef)@{(id)kCTFontFeatureSettingsAttribute:
            [[settings copy] autorelease]});
    }
}
static NSCharacterSet *copyDescriptorCharacterSet(MineCTDescriptor *query) {
    @synchronized(query) {
        if(query->characterSet)return [query->characterSet retain];
        uint64_t native=query->coverageSource;
        if(!native) {
            MineCTDescriptor *resolved=query->hasIndex?query:resolvedDescriptor(query);
            if(!resolved)return nil;
            native=openDescriptorFile(resolved,query->points?:12);
            if(!native)return nil;
        }
        struct mine_font_cmap_range *ranges=NULL;
        @try {
            int32_t count=mine_font_cmap_ranges(native,NULL,0);
            if(count<0 || (uint64_t)count>SIZE_MAX/sizeof(*ranges))return nil;
            ranges=count?malloc((size_t)count*sizeof(*ranges)):NULL;if(count&&!ranges)return nil;
            if(mine_font_cmap_ranges(native,ranges,(uint32_t)count)!=count)return nil;
            NSMutableCharacterSet *set=[[[NSMutableCharacterSet alloc] init] autorelease];
            for(int32_t n=0;n<count;n++)[set addCharactersInRange:NSMakeRange(ranges[n].first,ranges[n].length)];
            query->characterSet=[set copy];return [query->characterSet retain];
        } @finally {free(ranges);if(!query->coverageSource)mine_font_close(native);}
    }
}
static NSDictionary *copyResolvedDescriptorTraits(MineCTDescriptor *descriptor){
    // Preserve explicitly supplied query attributes. Only actual file/face
    // descriptors augment their observed traits with the real post flag.
    NSDictionary *explicitTraits=descriptor->attributes[(id)kCTFontTraitsAttribute];
    if(!descriptor->hasIndex&&explicitTraits)return [explicitTraits copy];
    // A copied actual CTFont descriptor already owns its correct face metadata.
    if(descriptor->coverageSource)return [[descriptor->attributes objectForKey:(id)kCTFontTraitsAttribute] copy];
    MineCTDescriptor *resolved=descriptor->hasIndex?descriptor:resolvedDescriptor(descriptor);if(!resolved)return nil;
    NSDictionary *traits=resolved->attributes[(id)kCTFontTraitsAttribute];NSURL *url=resolved->attributes[(id)kCTFontURLAttribute];
    if(![url isKindOfClass:NSURL.class]||!url.isFileURL)return [traits copy];
    // A file-backed descriptor needs only the per-face post table here.
    // Preserve the FreeType path for formats HarfBuzz cannot read directly.
    int pitch=mine_host_font_file_fixed_pitch(url.path.UTF8String,resolved->index);
    if(pitch>=0)return [traitsWithFixedPitch(traits,pitch!=0) copy];
    uint64_t native=openDescriptorFile(resolved,descriptor->points?:12);
    if(!native)return [traits copy];BOOL fixed=NO,known=fixedPitchFromFace(native,&fixed);mine_font_close(native);
    return [(known?traitsWithFixedPitch(traits,fixed):traits) copy];
}
CFTypeRef CTFontDescriptorCopyAttribute(CTFontDescriptorRef ref,CFStringRef key) {
    @autoreleasepool {MineCTDescriptor *d=descriptorObject(ref);if(!d||!realString((id)key))return NULL;
        if(CFEqual(key,kCTFontTraitsAttribute))return (CFTypeRef)copyResolvedDescriptorTraits(d);
        id value=[d->attributes objectForKey:(id)key];
        if(!value && CFEqual(key,kCTFontSizeAttribute)&&d->points>0)value=@(d->points);
        if(!value && [(id)key isEqual:(id)kCTFontCharacterSetAttribute])return (CFTypeRef)copyDescriptorCharacterSet(d);
        if (!value && CFEqual(key, kCTFontVariationAxesAttribute)) {
            CTFontRef font = CTFontCreateWithFontDescriptor(ref, 0, NULL);
            if (!font) return NULL;
            CFArrayRef axes = CTFontCopyVariationAxes(font);
            CFRelease(font);
            return axes;
        }
        // Catalog resolution supplies only the identity fields created by
        // identityAttributes. Other optional keys come from the descriptor itself.
        if(!value && (CFEqual(key,kCTFontURLAttribute) || CFEqual(key,kCTFontFamilyNameAttribute) ||
                      CFEqual(key,kCTFontDisplayNameAttribute) || CFEqual(key,kCTFontNameAttribute) ||
                      CFEqual(key,kCTFontStyleNameAttribute))) {
            MineCTDescriptor *resolved=resolvedDescriptor(d);
            if(resolved)value=[resolved->attributes objectForKey:(id)key];
        }
        return (CFTypeRef)[value retain];}
}
CFDictionaryRef CTFontDescriptorCopyAttributes(CTFontDescriptorRef ref) {
    MineCTDescriptor *descriptor = descriptorObject(ref);
    if (!descriptor) return NULL;
    if (descriptor->points && !descriptor->attributes[(id)kCTFontSizeAttribute]) {
        NSMutableDictionary *attributes = [descriptor->attributes mutableCopy];
        attributes[(id)kCTFontSizeAttribute] = @(descriptor->points);
        NSDictionary *result = [attributes copy];
        [attributes release];
        return (CFDictionaryRef)result;
    }
    return (CFDictionaryRef)[descriptor->attributes copy];
}
static BOOL matchesMandatory(MineCTDescriptor *query, MineCTDescriptor *found, NSSet *mandatory) {
    for (id key in mandatory) {
        id wanted = query->attributes[key], actual = found->attributes[key];
        if (!wanted || !realString(key)) return NO;
        if (!actual) actual = [(id)CTFontDescriptorCopyAttribute((CTFontDescriptorRef)found, (CFStringRef)key) autorelease];
        if (![wanted isEqual:actual]) return NO;
    }
    return YES;
}
static MineCTDescriptor *normalizedMatch(MineCTDescriptor *query, MineCTDescriptor *found) {
    NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithDictionary:query->attributes];
    [attributes addEntriesFromDictionary:found->attributes];
    return newDescriptor(attributes, query->points, found->index, YES);
}
static double descriptorDistance(MineCTDescriptor *query, MineCTDescriptor *actual) {
    NSDictionary *wanted = query->attributes[(id)kCTFontTraitsAttribute];
    NSDictionary *found = actual->attributes[(id)kCTFontTraitsAttribute];
    return fabs([wanted[(id)kCTFontWeightTrait] doubleValue] - [found[(id)kCTFontWeightTrait] doubleValue]) +
           fabs([wanted[(id)kCTFontSlantTrait] doubleValue] - [found[(id)kCTFontSlantTrait] doubleValue]);
}
static CFTypeRef matchingDescriptors(CTFontDescriptorRef ref, CFSetRef keys, BOOL single) {
    @autoreleasepool {
        MineCTDescriptor *query = descriptorObject(ref);
        NSSet *mandatory = (NSSet *)keys;
        if (!query || (mandatory && ![mandatory isKindOfClass:NSSet.class])) return NULL;
        if (query->coverageSource || query->hasIndex) {
            if (!matchesMandatory(query, query, mandatory)) return NULL;
            return single ? (CFTypeRef)[query retain] : (CFTypeRef)[[NSArray alloc] initWithObjects:query, nil];
        }
        uint64_t catalog = catalogForDescriptor(query);
        if (!catalog) return NULL;
        NSMutableArray *matches = single ? nil : [NSMutableArray array];
        MineCTDescriptor *best = nil;
        double distance = INFINITY;
        @try {
            int count = mine_font_catalog_count(catalog);
            for (int i = 0; i < count; ++i) {
                @autoreleasepool {
                    MineCTDescriptor *found = [descriptorFromCatalog(catalog, i) autorelease];
                    if (!found || !matchesDescriptor(query, found) || !matchesMandatory(query, found, mandatory))
                        continue;
                    MineCTDescriptor *normalized = [normalizedMatch(query, found) autorelease];
                    if (single) {
                        double candidate = descriptorDistance(query, found);
                        if (candidate < distance) {
                            [best release];
                            best = [normalized retain];
                            distance = candidate;
                        }
                        if (!candidate) break;
                    } else [matches addObject:normalized];
                }
            }
        } @finally { mine_font_catalog_destroy(catalog); }
        return single ? (CFTypeRef)best : matches.count ? (CFTypeRef)[matches copy] : NULL;
    }
}
CTFontDescriptorRef CTFontDescriptorCreateMatchingFontDescriptor(CTFontDescriptorRef query, CFSetRef mandatory) {
    return (CTFontDescriptorRef)matchingDescriptors(query, mandatory, YES);
}
CFArrayRef CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorRef query, CFSetRef mandatory) {
    return (CFArrayRef)matchingDescriptors(query, mandatory, NO);
}
CTFontCollectionRef CTFontCollectionCreateWithFontDescriptors(CFArrayRef input,CFDictionaryRef options) {
    @autoreleasepool {if(input&&![(id)input isKindOfClass:NSArray.class])return NULL;
        NSDictionary *opts=typedAttributes(options);if(!opts)return NULL;
        id remove=[opts objectForKey:(id)kCTFontCollectionRemoveDuplicatesOption];
        if(remove && ![remove isKindOfClass:NSNumber.class])return NULL;
        NSMutableArray *queries=[NSMutableArray array];for(id value in (NSArray *)input){if(!descriptorObject((CTFontDescriptorRef)value))return NULL;[queries addObject:value];}
        MineCTCollection *c=[MineCTCollection new];c->queries=[queries copy];c->removeDuplicates=[remove boolValue];return (CTFontCollectionRef)c;}
}
CTFontCollectionRef CTFontCollectionCreateFromAvailableFonts(CFDictionaryRef options) {
    return CTFontCollectionCreateWithFontDescriptors(NULL, options);
}
static CFArrayRef collectionMatches(CTFontCollectionRef ref, NSString *family, CFDictionaryRef options) {
    @autoreleasepool {
        if (![(id)ref isKindOfClass:MineCTCollection.class]) return NULL;
        NSDictionary *settings = typedAttributes(options);
        if (!settings) return NULL;
        NSNumber *remove = settings[(id)kCTFontCollectionRemoveDuplicatesOption];
        if (remove && ![remove isKindOfClass:NSNumber.class]) return NULL;

        MineCTCollection *collection = (id)ref;
        BOOL removeDuplicates = remove ? remove.boolValue : collection->removeDuplicates;
        NSArray *queries = collection->queries;
        if (!queries.count) {
            NSDictionary *attributes = family ? @{(id)kCTFontFamilyNameAttribute: family} : @{};
            queries = @[[newDescriptor(attributes, 0, 0, NO) autorelease]];
        }
        NSMutableArray *result = [NSMutableArray array];
        NSMutableSet *seen = removeDuplicates ? [NSMutableSet set] : nil;
        for (MineCTDescriptor *query in queries) {
            uint64_t catalog = catalogForDescriptor(query);
            if (!catalog) return NULL;
            @try {
                int count = mine_font_catalog_count(catalog);
                if (count < 0) return NULL;
                for (int i = 0; i < count; ++i) {
                    @autoreleasepool {
                        MineCTDescriptor *found = [descriptorFromCatalog(catalog, i) autorelease];
                        if (!found || !matchesDescriptor(query, found)) continue;
                        NSString *name = found->attributes[(id)kCTFontFamilyNameAttribute];
                        if (family && (!name.length || [name caseInsensitiveCompare:family] != NSOrderedSame)) continue;

                        if (removeDuplicates) {
                            NSString *file = [found->attributes[(id)kCTFontURLAttribute] path];
                            NSString *key = [NSString stringWithFormat:@"%@:%lld", file, (long long)found->index];
                            if ([seen containsObject:key]) continue;
                            [seen addObject:key];
                        }
                        [result addObject:found];
                    }
                }
            } @finally {
                mine_font_catalog_destroy(catalog);
            }
        }
        return (CFArrayRef)[result copy];
    }
}

CFArrayRef CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionRef ref) {
    return collectionMatches(ref, nil, NULL);
}

CFArrayRef CTFontCollectionCreateMatchingFontDescriptorsWithOptions(CTFontCollectionRef ref, CFDictionaryRef options) {
    return collectionMatches(ref, nil, options);
}

CFArrayRef CTFontCollectionCreateMatchingFontDescriptorsForFamily(CTFontCollectionRef ref, CFStringRef family, CFDictionaryRef options) {
    if (!realString((id)family) || ![(NSString *)family length]) return NULL;
    CFArrayRef matches = collectionMatches(ref, (NSString *)family, options);
    if (matches && !CFArrayGetCount(matches)) {
        CFRelease(matches);
        return NULL;
    }
    return matches;
}
static CTFontManagerError registrationError(int32_t result) {
    switch(result) {
    case MINE_FONT_REGISTER_OK: return 0;
    case MINE_FONT_REGISTER_NOT_FOUND: return kCTFontManagerErrorFileNotFound;
    case MINE_FONT_REGISTER_NO_PERMISSION: return kCTFontManagerErrorInsufficientPermissions;
    case MINE_FONT_REGISTER_FORMAT: return kCTFontManagerErrorUnrecognizedFormat;
    case MINE_FONT_REGISTER_INVALID: return kCTFontManagerErrorInvalidFontData;
    case MINE_FONT_REGISTER_ALREADY: return kCTFontManagerErrorAlreadyRegistered;
    case MINE_FONT_REGISTER_DUPLICATE: return kCTFontManagerErrorDuplicatedName;
    case MINE_FONT_REGISTER_PATH: return kCTFontManagerErrorInvalidFilePath;
    case MINE_FONT_REGISTER_NOT_REGISTERED: return kCTFontManagerErrorNotRegistered;
    case MINE_FONT_REGISTER_IN_USE: return kCTFontManagerErrorInUse;
    default: return kCTFontManagerErrorRegistrationFailed;
    }
}

CFArrayRef CTFontManagerCopyAvailableFontFamilyNames(void) {
    @autoreleasepool {
        NSMutableData *buffer = [NSMutableData dataWithLength:4096];
        int count;
        while ((count = mine_font_families(buffer.mutableBytes, (uint32_t)buffer.length)) >
               (NSInteger)buffer.length)
            buffer.length = count;
        if (count < 0) return NULL;
        NSMutableArray *families = [NSMutableArray array];
        const char *names = buffer.bytes;
        for (int at = 0; at < count; at += strlen(names + at) + 1) {
            NSString *family = [NSString stringWithUTF8String:names + at];
            if (family) [families addObject:family];
        }
        return (CFArrayRef)[families copy];
    }
}

static bool updateFontRegistration(CFURLRef ref,CTFontManagerScope scope,CFErrorRef *error,
                                   int32_t (*operation)(const char *)) {
    if(error)*error=NULL;
    @autoreleasepool {
        NSURL *url=[(id)ref isKindOfClass:NSURL.class]?(id)ref:nil;
        CTFontManagerError status;
        if(scope!=kCTFontManagerScopeProcess)status=kCTFontManagerErrorUnsupportedScope;
        else if(!url.isFileURL||!url.fileSystemRepresentation)status=kCTFontManagerErrorInvalidFilePath;
        else status=registrationError(operation(url.fileSystemRepresentation));
        if(!status) {
            CFNotificationCenterPostNotification(CFNotificationCenterGetLocalCenter(),kCTFontManagerRegisteredFontsChangedNotification,NULL,NULL,true);
            return true;
        }
        if(error) {
            NSDictionary *info=url?@{NSURLErrorKey:url,(id)kCTFontManagerErrorFontURLsKey:@[url]}:nil;
            *error=CFErrorCreate(NULL,kCTFontManagerErrorDomain,status,(CFDictionaryRef)info);
        }
        return false;
    }
}
bool CTFontManagerRegisterFontsForURL(CFURLRef ref,CTFontManagerScope scope,CFErrorRef *error) {
    return updateFontRegistration(ref,scope,error,mine_host_font_register_file);
}
bool CTFontManagerUnregisterFontsForURL(CFURLRef ref,CTFontManagerScope scope,CFErrorRef *error) {
    return updateFontRegistration(ref,scope,error,mine_host_font_unregister_file);
}
void CTFontManagerRegisterFontURLs(CFArrayRef values,CTFontManagerScope scope,bool enabled,
                                  bool (^handler)(CFArrayRef,bool)) {
    @autoreleasepool {
        if (![(id)values isKindOfClass:NSArray.class]) {
            if (handler) {
                CFErrorRef error=CFErrorCreate(NULL,kCTFontManagerErrorDomain,kCTFontManagerErrorInvalidFilePath,NULL);
                handler((CFArrayRef)@[(id)error],true);
                CFRelease(error);
            }
            return;
        }
        if (!enabled) {
            if (handler) {
                CFErrorRef error=CFErrorCreate(NULL,kCTFontManagerErrorDomain,kCTFontManagerErrorUnsupportedScope,
                    (CFDictionaryRef)@{(id)kCTFontManagerErrorFontURLsKey:(id)values});
                handler((CFArrayRef)@[(id)error],true);
                CFRelease(error);
            }
            return;
        }
        NSArray *urls=[[(NSArray *)values copy] autorelease];
        for (NSUInteger index=0; index<urls.count; ++index) {
            CFErrorRef error=NULL;
            if (CTFontManagerRegisterFontsForURL((CFURLRef)urls[index],scope,handler?&error:NULL)) continue;
            if (error) {
                BOOL last=index+1==urls.count;
                bool proceed=handler((CFArrayRef)@[(id)error],last);
                CFRelease(error);
                if (!proceed || last) return;
            }
        }
        if (handler) handler((CFArrayRef)@[],true);
    }
}

CFArrayRef CTFontManagerCreateFontDescriptorsFromURL(CFURLRef url) {
    @autoreleasepool {if(![(id)url isKindOfClass:NSURL.class]||![(NSURL *)url isFileURL])return NULL;
        uint64_t catalog=mine_font_catalog_create(MINE_FONT_CATALOG_FILE,[(NSURL *)url path].UTF8String);if(!catalog)return NULL;
        NSMutableArray *result=[NSMutableArray array];@try {int n=mine_font_catalog_count(catalog);if(n<0)return NULL;for(int i=0;i<n;i++){MineCTDescriptor *d=descriptorFromCatalog(catalog,i);if(!d)return NULL;[result addObject:d];[d release];}}
        @finally {mine_font_catalog_destroy(catalog);}return (CFArrayRef)[result copy];}
}
static MineCTDescriptor *descriptorFromFace(uint64_t font,NSDictionary *extra,CGFloat points) {
    struct mine_font_face_info info;if(mine_font_face_info(font,0,&info))return nil;
    NSMutableDictionary *attrs=[NSMutableDictionary dictionaryWithDictionary:extra?:@{}];
    const CFStringRef keys[]={kCTFontURLAttribute,kCTFontFamilyNameAttribute,kCTFontDisplayNameAttribute,kCTFontNameAttribute,kCTFontTraitsAttribute,kCTFontStyleNameAttribute,kCTFontSizeAttribute};
    for(unsigned i=0;i<7;i++)[attrs removeObjectForKey:(id)keys[i]];
    [attrs addEntriesFromDictionary:identityAttributes(nativeString(font,0,0),nativeString(font,0,1),nativeString(font,0,2),nativeString(font,0,3),nativeString(font,0,MINE_FONT_STRING_STYLE),info.weight,info.slant,info.traits)];
    if(points>0)[attrs setObject:@(points) forKey:(id)kCTFontSizeAttribute];
    BOOL fixed=NO;if(fixedPitchFromFace(font,&fixed))attrs[(id)kCTFontTraitsAttribute]=traitsWithFixedPitch(attrs[(id)kCTFontTraitsAttribute],fixed);
    MineCTDescriptor *descriptor=newDescriptor(attrs,points,info.face_index,YES);
    // Retain the actual face behind memory/graphics-font descriptors too. This
    // owned registry handle shares immutable font data, never an FT pointer.
    if(descriptor){descriptor->coverageSource=mine_font_copy_face(font,0,0);if(!descriptor->coverageSource){[descriptor release];return nil;}}
    return descriptor;
}
CTFontDescriptorRef CTFontManagerCreateFontDescriptorFromData(CFDataRef data) {
    @autoreleasepool {
        if (![(id)data isKindOfClass:NSData.class] || CFDataGetLength(data) <= 0) return NULL;
        uint64_t native = mine_font_open_memory(CFDataGetBytePtr(data), CFDataGetLength(data), 0, 12);
        if (!native) return NULL;
        MineCTDescriptor *result = descriptorFromFace(native, nil, 0);
        mine_font_close(native);
        return (CTFontDescriptorRef)result;
    }
}
static MineCTFont *newFont(uint64_t native,CGFloat points,const CGAffineTransform *matrix,MineCTDescriptor *hint,CGFontRef origin) {
    if(!native)return nil;
    if(!isfinite(points)||points<=0||points>16384||!finiteMatrix(matrix)){mine_font_close(native);return nil;}
    MineCTFont *font=[MineCTFont new];font->native=native;font->points=points;font->matrix=matrix?*matrix:CGAffineTransformIdentity;
    font->descriptor=descriptorFromFace(native,hint?hint->attributes:nil,points);
    BOOL sameOrigin=origin!=NULL;
    if(origin) {
        uint64_t base=mine_cgfont_native_face(origin);int32_t a=mine_font_variations(base,NULL,0),b=mine_font_variations(native,NULL,0);
        if(a<0||a!=b||a>256)sameOrigin=NO;
        else if(a) {
            struct mine_font_variation *first=calloc(a,sizeof(*first)),*second=calloc(a,sizeof(*second));
            sameOrigin=first&&second&&mine_font_variations(base,first,a)==a&&mine_font_variations(native,second,a)==a;
            for(int32_t i=0;sameOrigin&&i<a;i++)sameOrigin=first[i].tag==second[i].tag&&first[i].value==second[i].value;
            free(first);free(second);
        }
    }
    if(sameOrigin)font->graphics=CGFontRetain(origin);
    else {
        font->graphics=mine_cgfont_create_native_face(mine_font_copy_face(native,0,1));
        // A fresh varied CGFont owns actual new glyphs; preserve the original
        // data-provider lease independently until this CT owner is released.
        if(origin)font->graphicsOwner=CGFontRetain(origin);
    }
    if(!font->descriptor||!font->graphics||mine_font_face_info(native,0,&font->info)){[font release];return nil;}return font;
}
CTFontRef mine_ctfont_create_from_native(uint64_t native, CGFloat points) {
    @autoreleasepool { return (CTFontRef)newFont(mine_font_copy_face(native,0,points),points,NULL,nil,NULL); }
}
static uint64_t applyVariation(uint64_t native,NSDictionary *attrs,CGFloat points) {
    id dictionary=[attrs objectForKey:(id)kCTFontVariationAttribute];
    NSDictionary *traits=[attrs objectForKey:(id)kCTFontTraitsAttribute];
    if(traits&&![traits isKindOfClass:NSDictionary.class]){mine_font_close(native);return 0;}
    id weight=[traits objectForKey:(id)kCTFontWeightTrait];
    if(weight&&(![weight isKindOfClass:NSNumber.class]||!isfinite([weight doubleValue]))){mine_font_close(native);return 0;}
    // Explicit variation attributes override a normalized style request. Apply
    // implicit weight only when this actual file really has a wght axis.
    if(weight&&(!dictionary||[dictionary isKindOfClass:NSDictionary.class])) {
        int32_t count=mine_font_variations(native,NULL,0);
        if(count<0||count>256){mine_font_close(native);return 0;}
        struct mine_font_variation *axes=count>0&&count<=256?calloc(count,sizeof(*axes)):NULL;
        if(axes&&mine_font_variations(native,axes,count)==count)for(int32_t i=0;i<count;i++)if(axes[i].tag==0x77676874) {
            NSNumber *key=@(0x77676874u);NSMutableDictionary *merged=[NSMutableDictionary dictionaryWithDictionary:dictionary?:@{}];
            if(![merged objectForKey:key])[merged setObject:@(mine_font_opentype_weight([weight doubleValue])) forKey:key];
            dictionary=merged;break;
        }
        free(axes);
    }
    if(!dictionary)return native;
    if(![dictionary isKindOfClass:NSDictionary.class]){mine_font_close(native);return 0;}
    NSUInteger n=[dictionary count];if(n>UINT32_MAX){mine_font_close(native);return 0;}
    struct mine_font_variation *values=n?calloc(n,sizeof(*values)):NULL;if(n&&!values){mine_font_close(native);return 0;}
    uint64_t result=0;@try {NSUInteger i=0;for(id key in dictionary){id value=[dictionary objectForKey:key];if(![key isKindOfClass:NSNumber.class]||![value isKindOfClass:NSNumber.class])return 0;
        values[i++]=(struct mine_font_variation){[key unsignedIntValue],0,[value doubleValue]};}result=mine_font_copy_variations(native,values,n,points);}
    @finally {free(values);mine_font_close(native);}return result;
}
CTFontRef CTFontCreateWithName(CFStringRef name,CGFloat size,const CGAffineTransform *matrix) {
    @autoreleasepool {if(!realString((id)name)||!finiteMatrix(matrix)||!isfinite(size)||size<0)return NULL;CGFloat points=size?:12;
        NSString *requested=(NSString *)name;
        struct mine_font_info info;
        uint64_t native;
        if([requested isEqual:@".AppleSystemUIFont"]||[requested isEqual:@".AppleSystemUIFontBold"])
            native=mine_font_open_ui(NSLocale.preferredLanguages.firstObject.UTF8String,points,
                                     [requested isEqual:@".AppleSystemUIFontBold"]?.4:0,&info);
        else native=mine_font_open(requested.UTF8String,points,0,0,&info);
        // CoreText name construction requests the best available match. Keep
        // exact installed faces first and expose the selected face's true identity.
        // LastResort has special semantics; a generic host font cannot provide it.
        if(!native&&[(NSString *)name caseInsensitiveCompare:@"LastResort"]!=NSOrderedSame)
            native=mine_font_open([(NSString *)name UTF8String],points,0,1,&info);
        return (CTFontRef)newFont(native,points,matrix,nil,NULL);}
}
CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef ref,CGFloat size,const CGAffineTransform *matrix) {
    @autoreleasepool {MineCTDescriptor *query=descriptorObject(ref);if(!query||!finiteMatrix(matrix)||!isfinite(size)||size<0)return NULL;
        NSNumber *attributeSize=query->attributes[(id)kCTFontSizeAttribute];
        CGFloat points=size?:query->points?:[attributeSize doubleValue]?:12;
        uint64_t native;
        if(query->coverageSource)native=mine_font_copy_face(query->coverageSource,0,points);
        else {
            MineCTDescriptor *d=query->hasIndex?query:resolvedDescriptor(query);if(!d)return NULL;
            native=openDescriptorFile(d,points);
        }
        native=applyVariation(native,query->attributes,points);
        return (CTFontRef)newFont(native,points,matrix,query,NULL);}
}
CTFontRef CTFontCreateWithGraphicsFont(CGFontRef graphics,CGFloat size,const CGAffineTransform *matrix,CTFontDescriptorRef ref) {
    @autoreleasepool {uint64_t base=mine_cgfont_native_face(graphics);MineCTDescriptor *d=descriptorObject(ref);
        if(!base||(ref&&!d)||!finiteMatrix(matrix)||!isfinite(size)||size<0)return NULL;CGFloat points=size?:d?d->points?:12:12;
        uint64_t native=mine_font_copy_face(base,0,points);native=applyVariation(native,d?d->attributes:nil,points);return (CTFontRef)newFont(native,points,matrix,d,graphics);}
}
CTFontRef CTFontCreateCopyWithAttributes(CTFontRef ref,CGFloat size,const CGAffineTransform *matrix,CTFontDescriptorRef attrs) {
    @autoreleasepool {MineCTFont *source=fontObject(ref);MineCTDescriptor *changes=descriptorObject(attrs);
        if(!source||(attrs&&!changes)||!finiteMatrix(matrix)||!isfinite(size)||size<0)return NULL;CGFloat points=size?:source->points;CGAffineTransform transform=matrix?*matrix:source->matrix;
        NSMutableDictionary *merged=[NSMutableDictionary dictionaryWithDictionary:source->descriptor->attributes];
        const CFStringRef identities[]={kCTFontNameAttribute,kCTFontFamilyNameAttribute,kCTFontDisplayNameAttribute,kCTFontURLAttribute};
        BOOL changesIdentity=NO;for(unsigned i=0;changes&&i<4;i++)changesIdentity|=[changes->attributes objectForKey:(id)identities[i]]!=nil;
        // Resolved URL/index/name describe one source face. An explicit new
        // identity must not be constrained to that old file or TTC index.
        if(changesIdentity)for(unsigned i=0;i<4;i++)[merged removeObjectForKey:(id)identities[i]];
        if(changes)[merged addEntriesFromDictionary:changes->attributes];
        MineCTDescriptor *hint=[newDescriptor(merged,points,changesIdentity?changes->index:source->descriptor->index,changesIdentity?changes->hasIndex:source->descriptor->hasIndex) autorelease];
        if(!changesIdentity&&changes&&[changes->attributes objectForKey:(id)kCTFontTraitsAttribute]&&mine_font_variations(source->native,NULL,0)==0) {
            [merged removeObjectForKey:(id)kCTFontNameAttribute];[merged removeObjectForKey:(id)kCTFontURLAttribute];[merged removeObjectForKey:(id)kCTFontDisplayNameAttribute];
            hint=[newDescriptor(merged,points,0,NO) autorelease];changesIdentity=YES;
        }
        if(changesIdentity)return CTFontCreateWithFontDescriptor((CTFontDescriptorRef)hint,points,&transform);
        uint64_t native=mine_font_copy_face(source->native,0,points);native=applyVariation(native,merged,points);MineCTFont *copy=newFont(native,points,&transform,hint,source->graphics);
        if(copy&&source->graphicsOwner){if(copy->graphicsOwner)CGFontRelease(copy->graphicsOwner);copy->graphicsOwner=CGFontRetain(source->graphicsOwner);}return (CTFontRef)copy;}
}
CTFontRef CTFontCreateUIFontForLanguage(CTFontUIFontType type,CGFloat size,CFStringRef language) {
    @autoreleasepool {
        if (type > kCTFontUIFontControlContent || (language && !realString((id)language)) ||
            !isfinite(size) || size < 0) return NULL;
        static const uint8_t defaultSizes[] = {
            13,13,13,13,11,11,9,9,12,13,10,13,13,13,13,13,13,11,13,11,11,11,10,13,11,11,13,
        };
        CGFloat points = size ? size : defaultSizes[type];
        if (type == kCTFontUIFontUserFixedPitch) return CTFontCreateWithName(CFSTR("monospace"), points, NULL);
        struct mine_font_info info;
        BOOL bold = type == kCTFontUIFontEmphasizedSystem || type == kCTFontUIFontSmallEmphasizedSystem ||
            type == kCTFontUIFontMiniEmphasizedSystem || type == kCTFontUIFontEmphasizedSystemDetail ||
            type == kCTFontUIFontMenuTitle || type == kCTFontUIFontWindowTitle || type == kCTFontUIFontAlertHeader;
        NSString *preferred=(NSString *)language ?: NSLocale.preferredLanguages.firstObject;
        uint64_t native=mine_font_open_ui(preferred.UTF8String,points,bold ? .4 : 0,&info);
        return (CTFontRef)newFont(native,points,NULL,nil,NULL);
    }
}
uint64_t mine_ctfont_native(CTFontRef ref) {return fontObject(ref)?fontObject(ref)->native:0;}
CGAffineTransform mine_ctfont_matrix(CTFontRef ref) {MineCTFont *font=fontObject(ref);return font?font->matrix:CGAffineTransformIdentity;}
CTFontRef mine_ctfont_copy_slot(CTFontRef ref,uint32_t slot) {
    @autoreleasepool {MineCTFont *font=fontObject(ref);if(!font)return NULL;if(!slot)return (CTFontRef)[font retain];
        return (CTFontRef)newFont(mine_font_copy_face(font->native,slot,0),font->points,&font->matrix,font->descriptor,NULL);}
}
CTFontRef CTFontCreateForStringWithLanguage(CTFontRef ref,CFStringRef text,CFRange range,CFStringRef language) {
    @autoreleasepool {MineCTFont *font=fontObject(ref);if(!font||!realString((id)text)||
        (language&&!realString((id)language))||range.location<0||range.length<0)return NULL;
        NSString *s=(id)text;NSUInteger n=s.length;if((uint64_t)range.location>n||(uint64_t)range.length>n-range.location||n>UINT32_MAX)return NULL;
        if(!range.length)return (CTFontRef)[font retain];UniChar *units=n?malloc(n*sizeof(*units)):NULL;if(n&&!units)return NULL;
        CTFontRef result=NULL;@try {[s getCharacters:units range:NSMakeRange(0,n)];struct mine_font_shape_options options={0};
            options.language=[(NSString *)language UTF8String];
            int count=mine_font_shape_with_options(font->native,units,n,range.location,range.length,&options,NULL,0,NULL);if(count<0)return NULL;
            struct mine_glyph *glyphs=count?calloc(count,sizeof(*glyphs)):NULL;if(count&&!glyphs)return NULL;
            @try {if(mine_font_shape_with_options(font->native,units,n,range.location,range.length,&options,glyphs,count,NULL)!=count)return NULL;
                uint32_t slot=0;for(int i=0;i<count;i++)if(glyphs[i].font_slot){slot=glyphs[i].font_slot;break;}result=mine_ctfont_copy_slot(ref,slot);}
            @finally {free(glyphs);}}
        @finally {free(units);}return result;}
}
CTFontRef CTFontCreateForString(CTFontRef ref,CFStringRef text,CFRange range) {
    return CTFontCreateForStringWithLanguage(ref,text,range,NULL);
}
CFTypeRef CTFontCopyAttribute(CTFontRef ref,CFStringRef key) {
    @autoreleasepool {MineCTFont *font=fontObject(ref);if(!font||!realString((id)key))return NULL;if(CFEqual(key,kCTFontCharacterSetAttribute))return CTFontDescriptorCopyAttribute((CTFontDescriptorRef)font->descriptor,key);if(CFEqual(key,kCTFontVariationAttribute))return (CFTypeRef)CTFontCopyVariation(ref);return (CFTypeRef)[[font->descriptor->attributes objectForKey:(id)key] retain];}
}
CFStringRef CTFontCopyFamilyName(CTFontRef ref) {@autoreleasepool {MineCTFont *font=fontObject(ref);return font?(CFStringRef)[nativeString(font->native,0,MINE_FONT_STRING_FAMILY) copy]:NULL;}}
CFStringRef CTFontCopyFullName(CTFontRef ref) { return CTFontCopyName(ref, kCTFontFullNameKey); }
CFStringRef CTFontCopyPostScriptName(CTFontRef ref) {@autoreleasepool {MineCTFont *font=fontObject(ref);return font?(CFStringRef)[nativeString(font->native,0,MINE_FONT_STRING_POSTSCRIPT_NAME) copy]:NULL;}}
CFStringRef CTFontCopyName(CTFontRef ref,CFStringRef key) {
    @autoreleasepool {MineCTFont *font=fontObject(ref);if(!font||!realString((id)key))return NULL;
        if(CFEqual(key,kCTFontPostScriptNameKey))return CTFontCopyPostScriptName(ref);
        if(CFEqual(key,kCTFontFullNameKey))return (CFStringRef)[nativeString(font->native,0,MINE_FONT_STRING_DISPLAY_NAME) copy];
        if(CFEqual(key,kCTFontStyleNameKey)){
            CFStringRef style=(CFStringRef)[nativeString(font->native,0,MINE_FONT_STRING_STYLE) copy];
            if(style)return style;
            CFDataRef table=CGFontCopyTableForTag(font->graphics,0x6e616d65);
            if(!table)return NULL;
            style=mineCopySFNTName(table,2,nil,NULL);
            CFRelease(table);
            return style;
        }
        if(CFEqual(key,kCTFontCopyrightNameKey)||CFEqual(key,kCTFontUniqueNameKey)){
            CFDataRef table=CGFontCopyTableForTag(font->graphics,0x6e616d65);if(!table)return NULL;
            CFStringRef value=mineCopySFNTName(table,CFEqual(key,kCTFontCopyrightNameKey)?0:3,nil,NULL);CFRelease(table);return value;
        }
        id value=(id)CTFontCopyAttribute(ref,key);if(value&&!realString(value)){[value release];return NULL;}return (CFStringRef)value;
    }
}
CFStringRef CTFontCopyLocalizedName(CTFontRef ref,CFStringRef key,CFStringRef *actualLanguage) {
    if(actualLanguage)*actualLanguage=NULL;
    @autoreleasepool {
        MineCTFont *font=fontObject(ref);
        if(!font||!realString((id)key))return NULL;
        uint16_t name;
        if(CFEqual(key,kCTFontCopyrightNameKey))name=0;
        else if(CFEqual(key,kCTFontFamilyNameKey))name=1;
        else if(CFEqual(key,kCTFontStyleNameKey))name=2;
        else if(CFEqual(key,kCTFontUniqueNameKey))name=3;
        else if(CFEqual(key,kCTFontFullNameKey))name=4;
        else if(CFEqual(key,kCTFontPostScriptNameKey))name=6;
        else return NULL;

        CFDataRef table=CGFontCopyTableForTag(font->graphics,0x6e616d65);
        if(table) {
            CFStringRef localized=mineCopySFNTName(table,name,[NSLocale preferredLanguages],actualLanguage);
            CFRelease(table);
            if(localized)return localized;
        }
        return CTFontCopyName(ref,key);
    }
}
CTFontDescriptorRef CTFontCopyFontDescriptor(CTFontRef ref){MineCTFont *font=fontObject(ref);return font?(CTFontDescriptorRef)[font->descriptor retain]:NULL;}
CFDataRef CTFontCopyTable(CTFontRef ref,CTFontTableTag tag,CTFontTableOptions options){
    MineCTFont *font=fontObject(ref);return font&&!(options&~(CTFontTableOptions)kCTFontTableOptionExcludeSynthetic)?CGFontCopyTableForTag(font->graphics,tag):NULL;
}
CFDictionaryRef CTFontCopyVariation(CTFontRef ref) {
    @autoreleasepool {MineCTFont *font=fontObject(ref);if(!font)return NULL;int n=mine_font_variations(font->native,NULL,0);if(n<=0)return NULL;
        struct mine_font_variation *axes=calloc(n,sizeof(*axes));if(!axes)return NULL;NSMutableDictionary *result=[NSMutableDictionary dictionary];
        @try {if(mine_font_variations(font->native,axes,n)!=n)return NULL;for(int i=0;i<n;i++)[result setObject:@(axes[i].value) forKey:@(axes[i].tag)];}
        @finally {free(axes);}return (CFDictionaryRef)[result copy];}
}
CFArrayRef CTFontCopyVariationAxes(CTFontRef ref) {
    @autoreleasepool {
        CFDataRef table = CTFontCopyTable(ref, 0x66766172, 0); // fvar
        if (!table) return NULL;
        const uint8_t *data = CFDataGetBytePtr(table);
        const size_t length = CFDataGetLength(table);
        CFDataRef names = NULL;
        @try {
            if (length < 16 || mineName16(data) != 1) return NULL;
            const size_t offset = mineName16(data + 4), count = mineName16(data + 8);
            const size_t stride = mineName16(data + 10);
            if (offset < 16 || offset > length || stride < 20 || !count || count > (length - offset) / stride)
                return NULL;
            names = CTFontCopyTable(ref, 0x6e616d65, 0); // name
            NSMutableArray *axes = [NSMutableArray arrayWithCapacity:count];
            for (size_t i = 0; i < count; ++i) {
                const uint8_t *axis = data + offset + i * stride;
                const double minimum = (int32_t)mineName32(axis + 4) / 65536.0;
                const double initial = (int32_t)mineName32(axis + 8) / 65536.0;
                const double maximum = (int32_t)mineName32(axis + 12) / 65536.0;
                if (minimum > initial || initial > maximum) return NULL;
                NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithDictionary:@{
                    (id)kCTFontVariationAxisIdentifierKey: @(mineName32(axis)),
                    (id)kCTFontVariationAxisMinimumValueKey: @(minimum),
                    (id)kCTFontVariationAxisDefaultValueKey: @(initial),
                    (id)kCTFontVariationAxisMaximumValueKey: @(maximum),
                }];
                if (names) {
                    NSString *name = (id)mineCopySFNTName(names, mineName16(axis + 18), [NSLocale preferredLanguages], NULL);
                    if (name) entry[(id)kCTFontVariationAxisNameKey] = [name autorelease];
                }
                [axes addObject:[[entry copy] autorelease]];
            }
            return (CFArrayRef)[axes copy];
        } @finally {
            if (names) CFRelease(names);
            CFRelease(table);
        }
    }
}

CTFontDescriptorRef CTFontDescriptorCreateCopyWithVariation(CTFontDescriptorRef ref, CFNumberRef axisId, CGFloat value) {
    @autoreleasepool {
        MineCTDescriptor *descriptor = descriptorObject(ref);
        if (!descriptor || ![(id)axisId isKindOfClass:NSNumber.class] || !isfinite(value)) return NULL;
        NSDictionary *old = descriptor->attributes[(id)kCTFontVariationAttribute];
        NSMutableDictionary *axes = [old isKindOfClass:NSDictionary.class] ?
            [[old mutableCopy] autorelease] : [NSMutableDictionary dictionary];
        axes[(id)axisId] = @(value);
        return CTFontDescriptorCreateCopyWithAttributes(ref, (CFDictionaryRef)@{(id)kCTFontVariationAttribute: axes});
    }
}
CFArrayRef CTFontCopyAvailableTables(CTFontRef ref,CTFontTableOptions options) {
    (void)options;MineCTFont *font=fontObject(ref);if(!font)return NULL;int n=mine_font_table_tags(font->native,NULL,0);if(n<0)return NULL;
    uint32_t *tags=n?calloc(n,sizeof(*tags)):NULL;const void **values=n?calloc(n,sizeof(*values)):NULL;if(n&&(!tags||!values)){free(tags);free(values);return NULL;}
    CFArrayRef result=NULL;if(mine_font_table_tags(font->native,tags,n)==n){for(int i=0;i<n;i++)values[i]=(const void *)(uintptr_t)tags[i];result=CFArrayCreate(NULL,values,n,NULL);}free(tags);free(values);return result;
}
CGFontRef CTFontCopyGraphicsFont(CTFontRef ref,CTFontDescriptorRef *attributes) {
    MineCTFont *font=fontObject(ref);if(!font)return NULL;if(attributes)*attributes=(CTFontDescriptorRef)[font->descriptor retain];return CGFontRetain(font->graphics);
}
CGFloat CTFontGetSize(CTFontRef ref) {MineCTFont *font=fontObject(ref);return font?font->points:0;}
CGFloat CTFontGetAscent(CTFontRef ref) {MineCTFont *font=fontObject(ref);return font?font->info.ascent:0;}
CGFloat CTFontGetDescent(CTFontRef ref) {MineCTFont *font=fontObject(ref);return font?-font->info.descent:0;}
CGFloat CTFontGetLeading(CTFontRef ref) {MineCTFont *font=fontObject(ref);return font?font->info.leading:0;}
uint32_t CTFontGetUnitsPerEm(CTFontRef ref) {
    MineCTFont *font = fontObject(ref);
    return font ? font->info.units_per_em : 0;
}
CTFontSymbolicTraits CTFontGetSymbolicTraits(CTFontRef ref) {
    MineCTFont *font = fontObject(ref);
    if (!font) return 0;
    NSDictionary *traits = font->descriptor->attributes[(id)kCTFontTraitsAttribute];
    return [traits[(id)kCTFontSymbolicTrait] unsignedIntValue];
}
static BOOL readFontTable(MineCTFont *font, uint32_t tag, size_t offset, uint8_t *output, size_t size) {
    if (!font) return NO;
    CFDataRef table = CGFontCopyTableForTag(font->graphics, tag);
    if (!table) return NO;
    size_t length = CFDataGetLength(table);
    BOOL valid = offset <= length && size <= length - offset;
    if (valid) memcpy(output, CFDataGetBytePtr(table) + offset, size);
    CFRelease(table);
    return valid;
}
static CGFloat verticalFontMetric(MineCTFont *font, int units) {
    if (!font || !font->info.units_per_em) return 0;
    return units * font->points / font->info.units_per_em * hypot(font->matrix.c, font->matrix.d);
}
static CGFloat underlineMetric(CTFontRef ref, size_t offset) {
    MineCTFont *font = fontObject(ref);
    uint8_t bytes[2];
    return readFontTable(font, 0x706f7374, offset, bytes, sizeof(bytes))
        ? verticalFontMetric(font, (int16_t)mineName16(bytes)) : 0;
}
CGFloat CTFontGetUnderlinePosition(CTFontRef ref) { return underlineMetric(ref, 8); }
CGFloat CTFontGetUnderlineThickness(CTFontRef ref) { return underlineMetric(ref, 10); }
CGFloat CTFontGetSlantAngle(CTFontRef ref) {
    MineCTFont *font = fontObject(ref);
    if (!font) return 0;
    uint8_t bytes[4];
    double degrees = readFontTable(font, 0x706f7374, 4, bytes, sizeof(bytes))
        ? (int32_t)mineName32(bytes) / 65536.0 : 0;
    const double radiansPerDegree = 0.017453292519943295;
    double rise = -tan(degrees * radiansPerDegree);
    return -atan2(font->matrix.a * rise + font->matrix.c,
                  font->matrix.b * rise + font->matrix.d) / radiansPerDegree;
}
CGRect CTFontGetBoundingBox(CTFontRef ref) {
    MineCTFont *font = fontObject(ref);
    uint8_t bytes[8];
    if (!readFontTable(font, 0x68656164, 36, bytes, sizeof(bytes)) || !font->info.units_per_em)
        return CGRectNull;
    double scale = font->points / font->info.units_per_em;
    int xMin = (int16_t)mineName16(bytes), yMin = (int16_t)mineName16(bytes + 2);
    int xMax = (int16_t)mineName16(bytes + 4), yMax = (int16_t)mineName16(bytes + 6);
    return CGRectApplyAffineTransform(CGRectMake(xMin * scale, yMin * scale,
        (xMax - xMin) * scale, (yMax - yMin) * scale), font->matrix);
}
static CGFloat letterHeight(CTFontRef ref, size_t offset, uint32_t letter) {
    MineCTFont *font = fontObject(ref);
    if (!font) return 0;
    uint8_t bytes[2];
    if (readFontTable(font, 0x4f532f32, offset, bytes, sizeof(bytes))) {
        int height = (int16_t)mineName16(bytes);
        if (height > 0) return verticalFontMetric(font, height);
    }
    uint32_t glyph = 0;
    struct mine_font_glyph_metrics metrics;
    if (mine_font_map_scalars(font->native, &letter, 1, &glyph) || !glyph ||
        mine_font_glyph_metrics(font->native, &glyph, 1, &metrics)) return 0;
    return (metrics.y_min + metrics.height) * hypot(font->matrix.c, font->matrix.d);
}
CGFloat CTFontGetXHeight(CTFontRef ref) { return letterHeight(ref, 86, 'x'); }
CGFloat CTFontGetCapHeight(CTFontRef ref) { return letterHeight(ref, 88, 'H'); }
void CTFontDrawGlyphs(CTFontRef ref, const CGGlyph *glyphs, const CGPoint *positions, size_t count,
                      CGContextRef context) {
    MineCTFont *font = fontObject(ref);
    if (!font || !context || (count && (!glyphs || !positions))) return;
    CGMutablePathRef all = CGPathCreateMutable();
    if (!all) return;
    CGContextSetFont(context, font->graphics);
    CGContextSetFontSize(context, font->points);
    CGAffineTransform saved = CGContextGetTextMatrix(context);
    // CTFontCreatePathForGlyph already applies the font matrix. Compose the
    // caller's text transform before placing each origin in user space.
    CGAffineTransform transform = saved;
    transform.tx = 0;
    transform.ty = 0;
    CGAffineTransform origin = CGAffineTransformMakeTranslation(saved.tx, saved.ty);
    @try {
        for (size_t i = 0; i < count; ++i) {
            CGAffineTransform position = transform;
            position.tx = positions[i].x;
            position.ty = positions[i].y;
            CGPathRef glyph = CTFontCreatePathForGlyph(ref, glyphs[i], &position);
            if (glyph) { CGPathAddPath(all, NULL, glyph); CGPathRelease(glyph); }
        }
        CGContextSetTextMatrix(context, origin);
        mine_cgcontext_draw_text_path(context, all, NULL);
    } @finally {
        CGContextSetTextMatrix(context, saved);
        CGPathRelease(all);
    }
}
CFArrayRef CTFontCopyDefaultCascadeListForLanguages(CTFontRef ref, CFArrayRef languages) {
    @autoreleasepool {
        MineCTFont *font = fontObject(ref);
        if (!font || (languages && ![(id)languages isKindOfClass:NSArray.class])) return NULL;
        NSArray *preferred = languages ? (NSArray *)languages : [NSLocale preferredLanguages];
        if (preferred.count > UINT32_MAX) return NULL;
        const char **tags = preferred.count ? calloc(preferred.count, sizeof(*tags)) : NULL;
        if (preferred.count && !tags) return NULL;
        uint64_t catalog = 0;
        @try {
            for (NSUInteger i = 0; i < preferred.count; ++i) {
                id value = [preferred objectAtIndex:i];
                if (!realString(value) || !(tags[i] = [value UTF8String])) return NULL;
            }
            catalog = mine_font_catalog_create_cascade(font->native, tags, (uint32_t)preferred.count);
        } @finally { free(tags); }
        if (!catalog) return NULL;
        @try {
            int count = mine_font_catalog_count(catalog);
            if (count < 0) return NULL;
            NSMutableArray *result = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
            for (int i = 0; i < count; ++i) {
                MineCTDescriptor *entry = descriptorFromCatalog(catalog, i);
                if (!entry) return NULL;
                [result addObject:entry];
                [entry release];
            }
            return (CFArrayRef)[result copy];
        } @finally { mine_font_catalog_destroy(catalog); }
    }
}
bool CTFontGetGlyphsForCharacters(CTFontRef ref,const UniChar *chars,CGGlyph *glyphs,CFIndex count) {
    MineCTFont *font=fontObject(ref);if(!font||count<0||count>UINT32_MAX||(count&&(!chars||!glyphs)))return false;
    // Cross the native font boundary once per batch, rather than taking the
    // bridge and shared font lock separately for every UTF-16 character.
    // Keep the low-surrogate output slot zero, including across batch edges.
    enum { capacity=128 };
    uint32_t scalars[capacity],mapped[capacity];
    CFIndex indices[capacity];
    bool all=true;
    for(CFIndex i=0;i<count;){
        uint32_t used=0;
        while(i<count&&used<capacity){
            indices[used]=i;
            uint32_t scalar=chars[i++];
            if(scalar>=0xd800&&scalar<=0xdbff&&i<count&&chars[i]>=0xdc00&&chars[i]<=0xdfff){
                scalar=0x10000+((scalar-0xd800)<<10)+(chars[i]-0xdc00);
                glyphs[i++]=0;
            }
            scalars[used++]=scalar;
        }
        int error=mine_font_map_scalars(font->native,scalars,used,mapped);
        for(uint32_t n=0;n<used;n++){
            uint32_t gid=error?0:mapped[n];
            if(gid>UINT16_MAX)gid=0;
            glyphs[indices[n]]=(CGGlyph)gid;
            all&=gid!=0;
        }
    }
    return all;
}
CGGlyph CTFontGetGlyphWithName(CTFontRef ref,CFStringRef name) {MineCTFont *font=fontObject(ref);return font&&realString((id)name)?mine_font_glyph_with_name(font->native,[(NSString *)name UTF8String]):0;}
static struct mine_font_glyph_metrics *metricsFor(MineCTFont *font,const CGGlyph *glyphs,CFIndex count) {
    if(!font||count<0||count>UINT32_MAX||(count&&!glyphs))return NULL;
    uint32_t *ids=count?calloc(count,sizeof(*ids)):NULL;struct mine_font_glyph_metrics *metrics=calloc(count?:1,sizeof(*metrics));if(!metrics||(count&&!ids)){free(ids);free(metrics);return NULL;}
    for(CFIndex i=0;i<count;i++)ids[i]=glyphs[i];if(mine_font_glyph_metrics(font->native,ids,count,metrics)){free(metrics);metrics=NULL;}free(ids);return metrics;
}
static CGPoint transformPoint(CGAffineTransform m,CGFloat x,CGFloat y) {return NSMakePoint(m.a*x+m.c*y+m.tx,m.b*x+m.d*y+m.ty);}
static CGSize transformSize(CGAffineTransform m,CGFloat x,CGFloat y) {return NSMakeSize(m.a*x+m.c*y,m.b*x+m.d*y);}
double CTFontGetAdvancesForGlyphs(CTFontRef ref,CTFontOrientation orientation,const CGGlyph *glyphs,CGSize *out,CFIndex count) {
    MineCTFont *font=fontObject(ref);if(orientation>2)return 0;struct mine_font_glyph_metrics *metrics=metricsFor(font,glyphs,count);if(!metrics)return 0;
    double sum=0;for(CFIndex i=0;i<count;i++){BOOL vertical=orientation==kCTFontOrientationVertical;CGSize value=transformSize(font->matrix,vertical?0:metrics[i].advance_x,vertical?metrics[i].vertical_advance:0);if(out)out[i]=value;sum+=vertical?value.height:value.width;}free(metrics);return sum;
}
CGRect CTFontGetBoundingRectsForGlyphs(CTFontRef ref,CTFontOrientation orientation,const CGGlyph *glyphs,CGRect *out,CFIndex count) {
    MineCTFont *font=fontObject(ref);if(orientation>2)return CGRectNull;struct mine_font_glyph_metrics *metrics=metricsFor(font,glyphs,count);if(!metrics)return CGRectNull;
    CGRect total=CGRectNull;for(CFIndex i=0;i<count;i++){double x=metrics[i].x_min,y=metrics[i].y_min,w=metrics[i].width,h=metrics[i].height;if(orientation==kCTFontOrientationVertical){x-=metrics[i].vertical_origin_x;y-=metrics[i].vertical_origin_y;}
        CGPoint p[4]={transformPoint(font->matrix,x,y),transformPoint(font->matrix,x+w,y),transformPoint(font->matrix,x,y+h),transformPoint(font->matrix,x+w,y+h)};double left=p[0].x,right=left,bottom=p[0].y,top=bottom;
        for(int n=1;n<4;n++){left=ctMin(left,p[n].x);right=ctMax(right,p[n].x);bottom=ctMin(bottom,p[n].y);top=ctMax(top,p[n].y);}CGRect rect=NSMakeRect(left,bottom,right-left,top-bottom);if(out)out[i]=rect;
        if(i==0)total=rect;else{left=ctMin(total.origin.x,left);bottom=ctMin(total.origin.y,bottom);right=ctMax(NSMaxX(total),right);top=ctMax(NSMaxY(total),top);total=NSMakeRect(left,bottom,right-left,top-bottom);}}
    free(metrics);return count?total:CGRectZero;
}
void CTFontGetVerticalTranslationsForGlyphs(CTFontRef ref,const CGGlyph *glyphs,CGSize *out,CFIndex count) {
    MineCTFont *font=fontObject(ref);if(count&&!out)return;struct mine_font_glyph_metrics *metrics=metricsFor(font,glyphs,count);if(!metrics)return;
    for(CFIndex i=0;i<count;i++)out[i]=transformSize(font->matrix,metrics[i].vertical_origin_x,metrics[i].vertical_origin_y);free(metrics);
}
CGPathRef CTFontCreatePathForGlyph(CTFontRef ref,CGGlyph glyph,const CGAffineTransform *transform) {
    MineCTFont *font=fontObject(ref);if(!font||!finiteMatrix(transform))return NULL;int n=mine_font_glyph_outline(font->native,glyph,NULL,0);if(n<0)return NULL;
    struct mine_font_path_element *elements=n?calloc(n,sizeof(*elements)):NULL;if(n&&!elements)return NULL;CGPathRef path=NULL;
    if(mine_font_glyph_outline(font->native,glyph,elements,n)==n){CGAffineTransform m=font->matrix;
        if(transform){CGAffineTransform t=*transform;m=(CGAffineTransform){t.a*m.a+t.c*m.b,t.b*m.a+t.d*m.b,t.a*m.c+t.c*m.d,t.b*m.c+t.d*m.d,t.a*m.tx+t.c*m.ty+t.tx,t.b*m.tx+t.d*m.ty+t.ty};}
        path=mine_cgpath_create_elements(elements,n,&m);}free(elements);return path;
}
uint32_t CTGetCoreTextVersion(void) {return 0x00070000; /* Implemented 10.10 API profile; not the host OS version. */}

/* Caller owns this immutable snapshot of the selected face's actual traits. */
CFDictionaryRef CTFontCopyTraits(CTFontRef ref) {
    @autoreleasepool {MineCTFont *font=fontObject(ref);if(!font)return NULL;
        return (CFDictionaryRef)[[font->descriptor->attributes objectForKey:(id)kCTFontTraitsAttribute] copy];}
}

const CFStringRef kCTFontPriorityAttribute=CFSTR("CTFontPriority");
const CFStringRef kCTFontManagerRegisteredFontsChangedNotification=CFSTR("CTFontManagerRegisteredFontsChangedNotification");
CFStringRef CTFontCopyDisplayName(CTFontRef ref) {
    return CTFontCopyName(ref, kCTFontFullNameKey);
}
CTFontRef CTFontCreateCopyWithSymbolicTraits(CTFontRef ref, CGFloat size, const CGAffineTransform *matrix,
                                             CTFontSymbolicTraits symTraitValue, CTFontSymbolicTraits symTraitMask) {
    @autoreleasepool {
        MineCTFont *font = fontObject(ref);
        if (!font) return NULL;
        CTFontSymbolicTraits cur = CTFontGetSymbolicTraits(ref);
        CTFontSymbolicTraits next = (cur & ~symTraitMask) | (symTraitValue & symTraitMask);
        NSMutableDictionary *traits = [NSMutableDictionary dictionary];
        traits[(id)kCTFontSymbolicTrait] = @(next);
        if (symTraitMask & kCTFontBoldTrait)
            traits[(id)kCTFontWeightTrait] = (next & kCTFontBoldTrait) ? @0.4 : @0.0;
        if (symTraitMask & kCTFontItalicTrait)
            traits[(id)kCTFontSlantTrait] = (next & kCTFontItalicTrait) ? @0.15 : @0.0;
        CTFontDescriptorRef desc = CTFontDescriptorCreateWithAttributes((CFDictionaryRef)@{(id)kCTFontTraitsAttribute: traits});
        CTFontRef result = CTFontCreateCopyWithAttributes(ref, size > 0 ? size : font->points, matrix, desc);
        if (desc) CFRelease(desc);
        return result ?: CTFontCreateCopyWithAttributes(ref, size > 0 ? size : font->points, matrix, NULL);
    }
}
CTFontRef CTFontCreateWithQuickdrawInstance(const unsigned char *name, int16_t identifier, uint8_t style, CGFloat size) {
    (void)identifier; (void)style;
    @autoreleasepool {
        CGFloat pts = size > 0 ? size : 12.0;
        if (name && name[0]) {
            NSString *str = [[[NSString alloc] initWithBytes:name + 1 length:name[0] encoding:NSUTF8StringEncoding] autorelease];
            if (str) {
                CTFontRef font = CTFontCreateWithName((CFStringRef)str, pts, NULL);
                if (font) return font;
            }
        }
        return CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, pts, NULL);
    }
}
