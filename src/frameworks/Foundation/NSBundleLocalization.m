/* SPDX-License-Identifier: MIT -- actual .strings/.stringsdict bundle lookup.
 * Associated formatting rules travel with the immutable NSString, including a
 * Swift String Cocoa round trip. Equal texts from different bundles never share
 * a global rule table. ICU uses the resource's language for plural selection.
 */
#import "FoundationPrivate.h"
#import "NSBundleLocalizationPrivate.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <unicode/upluralrules.h>
@interface MineLocalizedFormatString : NSString {
@public
    NSString *_format,*_locale;
    NSDictionary *_rules;
    UPluralRules *_pluralRules;
}
- (instancetype)initWithRules:(NSDictionary *)rules locale:(NSString *)locale;
@end
@implementation MineLocalizedFormatString
- (instancetype)initWithRules:(NSDictionary *)rules locale:(NSString *)locale {
    if((self=[super init])){_format=[rules[@"NSStringLocalizedFormatKey"]copy];_rules=[rules copy];_locale=[locale copy];}return self;
}
- (NSUInteger)length{return _format.length;}
- (unichar)characterAtIndex:(NSUInteger)index{return[_format characterAtIndex:index];}
- (void)getCharacters:(unichar *)characters range:(NSRange)range {[_format getCharacters:characters range:range];}
- (void)dealloc {if(_pluralRules)uplrules_close(_pluralRules);[_format release];[_rules release];[_locale release];[super dealloc];}
@end
NSDictionary *mineLocalizedFormatRules(NSString *format) {return[format isKindOfClass:MineLocalizedFormatString.class]?((MineLocalizedFormatString *)format)->_rules:nil;}
NSString *mineLocalizedPluralCategory(NSString *format,double number) {
    if(![format isKindOfClass:MineLocalizedFormatString.class])mineRaise(NSInvalidArgumentException,@"A plural format must retain its bundle resource metadata");
    MineLocalizedFormatString *value=(id)format;
    @synchronized(value){
        UErrorCode error=U_ZERO_ERROR;
        if(!value->_pluralRules)value->_pluralRules=uplrules_openForType(value->_locale.UTF8String,UPLURAL_TYPE_CARDINAL,&error);
        if(U_FAILURE(error)||!value->_pluralRules)mineRaise(NSInvalidArgumentException,@"Cannot load plural rules for the localization");
        UChar category[32];int32_t length=uplrules_select(value->_pluralRules,number,category,32,&error);
        if(U_FAILURE(error)||length<0||length>32)mineRaise(NSInvalidArgumentException,@"Cannot select the localized plural category");
        return[NSString stringWithCharacters:category length:(NSUInteger)length];
    }
}
@interface NSBundle (MineStringTables)
- (NSDictionary *)mineTableAtPath:(NSString *)path;
@end
static char localizationCacheKey;
static NSDictionary *dictionaryAt(NSBundle *bundle,NSString *path) {
    if(!path)return nil;
    @synchronized(bundle){
        NSMutableDictionary *cache=objc_getAssociatedObject(bundle,&localizationCacheKey);
        if(!cache){cache=[NSMutableDictionary dictionary];objc_setAssociatedObject(bundle,&localizationCacheKey,cache,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
        id found=cache[path];if(found)return found==NSNull.null?nil:found;
        NSData *data=[NSData dataWithContentsOfFile:path];NSError *error=nil;
        found=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:&error]:nil;
        if(found&&![found isKindOfClass:NSDictionary.class])mineRaise(NSInvalidArgumentException,@"A stringsdict resource must contain a dictionary");
        if(data&&!found)mineRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Cannot parse stringsdict %@: %@",path,error.localizedDescription]);
        cache[path]=found?:NSNull.null;return found;
    }
}
static void validateRules(NSDictionary *rules) {
    if(![rules[@"NSStringLocalizedFormatKey"]isKindOfClass:NSString.class])mineRaise(NSInvalidArgumentException,@"A stringsdict entry requires NSStringLocalizedFormatKey");
    for(id name in rules){
        if([name isEqual:@"NSStringLocalizedFormatKey"])continue;
        id variable=rules[name];if(![name isKindOfClass:NSString.class]||![variable isKindOfClass:NSDictionary.class])mineRaise(NSInvalidArgumentException,@"Invalid stringsdict variable");
        if(![variable[@"NSStringFormatSpecTypeKey"]isEqual:@"NSStringPluralRuleType"])mineRaise(NSInvalidArgumentException,@"This stringsdict variable rule type is unsupported");
        if(![variable[@"NSStringFormatValueTypeKey"]isKindOfClass:NSString.class]||![variable[@"other"]isKindOfClass:NSString.class])mineRaise(NSInvalidArgumentException,@"A plural rule requires a value type and other variant");
        for(id category in variable){
            if(![category isKindOfClass:NSString.class]||![variable[category]isKindOfClass:NSString.class])mineRaise(NSInvalidArgumentException,@"A plural rule must contain string keys and values");
        }
    }
}
@implementation NSBundle (MineLocalization)
- (NSString *)mineLocalizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table {
    if(!key)return value?:@"";
    NSString *name = table.length ? table : @"Localizable";
    NSString *localized = [self mineLocalizedStringForKey:key
        rulesPath:[self pathForResource:name ofType:@"stringsdict"]
        stringsPath:[self pathForResource:name ofType:@"strings"]];
    return localized ?: (value.length ? value : key);
}
- (NSString *)mineLocalizedStringForKey:(NSString *)key rulesPath:(NSString *)path stringsPath:(NSString *)stringsPath {
    id rules=[dictionaryAt(self,path)objectForKey:key];
    if(rules){
        if(![rules isKindOfClass:NSDictionary.class])mineRaise(NSInvalidArgumentException,@"A stringsdict localization entry must be a dictionary");
        validateRules(rules);NSString *language=path.stringByDeletingLastPathComponent.lastPathComponent;
        if([language.pathExtension isEqual:@"lproj"])language=language.stringByDeletingPathExtension;else language=nil;
        if(!language.length||[language isEqual:@"Base"])language=self.developmentLocalization?:NSLocale.currentLocale.localeIdentifier;
        language=[NSLocale canonicalLocaleIdentifierFromString:language]?:language;
        return [[[MineLocalizedFormatString alloc]initWithRules:rules locale:language]autorelease];
    }
    id translated = [[self mineTableAtPath:stringsPath] objectForKey:key];
    return [translated isKindOfClass:NSString.class] ? translated : nil;
}
@end
