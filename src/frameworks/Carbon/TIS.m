/* SPDX-License-Identifier: MIT -- genuine Wayland/XKB source objects, no fallback layout. */
#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>
/* Public distributed notification identity: source facts recorded in research/value-sources.json. */
CFStringRef const kTISNotifySelectedKeyboardInputSourceChanged = CFSTR("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged");
#include <mine/keyboard_abi.h>
#include <stdlib.h>
#include <string.h>
CFStringRef const kTISPropertyInputSourceIsASCIICapable=CFSTR("TISPropertyInputSourceIsASCIICapable"),
 kTISPropertyInputSourceType=CFSTR("TISPropertyInputSourceType"),kTISPropertyLocalizedName=CFSTR("TISPropertyLocalizedName"),
 kTISPropertyUnicodeKeyLayoutData=CFSTR("TISPropertyUnicodeKeyLayoutData"),kTISTypeKeyboardInputMode=CFSTR("TISTypeKeyboardInputMode"),kTISTypeKeyboardLayout=CFSTR("TISTypeKeyboardLayout"),
 kTISPropertyInputSourceLanguages=CFSTR("TISPropertyInputSourceLanguages");
CFStringRef const kTISPropertyBundleID=CFSTR("TISPropertyBundleID"),
 kTISPropertyKeyLayoutNumber=CFSTR("TISPropertyKeyLayoutNumber"),
 kTISPropertyInputSourceID=CFSTR("TISPropertyInputSourceID"),
 kTISPropertyInputSourceCategory=CFSTR("TISPropertyInputSourceCategory"),
 kTISPropertyInputSourceIsEnabled=CFSTR("TISPropertyInputSourceIsEnabled"),
 kTISPropertyInputSourceIsSelected=CFSTR("TISPropertyInputSourceIsSelected"),
 kTISPropertyInputSourceIsSelectCapable=CFSTR("TISPropertyInputSourceIsSelectCapable"),
 kTISCategoryKeyboardInputSource=CFSTR("TISCategoryKeyboardInputSource");
@interface MineTISSource:NSObject {
 @public NSString *name, *identifier; NSData *layout; NSArray *languages; NSNumber *number;
 uint64_t generation;
 uint32_t group, groups, flags;
}
@end
@implementation MineTISSource
- (void)dealloc {
    [name release]; [identifier release]; [layout release]; [languages release]; [number release];
    [super dealloc];
}
@end

static NSArray *layoutLanguages(NSString *name) {
    // XKB group labels identify common language layouts with an English
    // language name followed by optional territory and variant information.
    if (!name.length) return @[];
    NSRange split = [name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" ("]];
    NSString *prefix = split.location == NSNotFound ? name : [name substringToIndex:split.location];
    static NSDictionary *languageCodes;
    @synchronized(MineTISSource.class) {
        if (!languageCodes) {
            NSLocale *english = [NSLocale localeWithLocaleIdentifier:@"en"];
            NSMutableDictionary *codes = [NSMutableDictionary dictionary];
            for (NSString *identifier in NSLocale.availableLocaleIdentifiers) {
                NSString *code = [identifier componentsSeparatedByString:@"_"].firstObject;
                if (code.length < 2 || code.length > 3) continue;
                NSString *label = [english displayNameForKey:NSLocaleLanguageCode value:code];
                if (label.length && !codes[label]) codes[label] = code;
            }
            languageCodes = [codes copy];
        }
    }
    NSString *language = languageCodes[prefix];
    return language ? @[language] : @[];
}

static TISInputSourceRef copySource(int32_t group){
 size_t capacity=mine_host_window_keyboard_snapshot(group,NULL,0);if(!capacity)return NULL;
 void *bytes=NULL;size_t count=0;BOOL filled=NO;
 for(unsigned attempt=0;attempt<3;attempt++){
  if(capacity<sizeof(struct mine_keyboard_snapshot)||capacity>16*1024*1024){free(bytes);return NULL;}
  void *next=realloc(bytes,capacity);if(!next){free(bytes);return NULL;}bytes=next;
  count=mine_host_window_keyboard_snapshot(group,bytes,capacity);if(count&&count<=capacity){filled=YES;break;}if(!count){free(bytes);return NULL;}capacity=count;
 }
 if(!filled){free(bytes);return NULL;}
 struct mine_keyboard_snapshot info;memcpy(&info,bytes,sizeof(info));
 if(info.version!=1||info.group>=info.groups||sizeof(info)+(uint64_t)info.name_bytes+info.data_bytes!=count){free(bytes);return NULL;}
 static uint64_t epoch;static NSMutableDictionary *sources;
 @synchronized(MineTISSource.class){
  if(!sources)sources=[NSMutableDictionary new];
  if(epoch!=info.generation){[sources removeAllObjects];epoch=info.generation;}
  NSNumber *key=[NSNumber numberWithUnsignedInt:info.group];MineTISSource *source=sources[key];
  if(!source){source=[MineTISSource new];const uint8_t *data=(uint8_t*)bytes+sizeof(info);source->flags=info.flags;
   source->generation=info.generation;source->group=info.group;source->groups=info.groups;
   if(info.name_bytes)source->name=[[NSString alloc]initWithBytes:data length:info.name_bytes encoding:NSUTF8StringEncoding];
   if((info.flags&MINE_KEYBOARD_UNICODE_DATA)&&info.data_bytes)source->layout=[[NSData alloc]initWithBytes:data+info.name_bytes length:info.data_bytes];
   source->number=[[NSNumber alloc]initWithUnsignedInt:info.group+1];
   source->identifier=[[NSString alloc]initWithFormat:@"org.mine.xkb.%u.%@",info.group,source->name ?: @""];
   source->languages=[layoutLanguages(source->name) retain];
   sources[key]=source;[source release];source=sources[key];
  }
  TISInputSourceRef result=(TISInputSourceRef)[source retain];free(bytes);return result;
 }
}
TISInputSourceRef TISCopyCurrentKeyboardInputSource(void){return copySource(MINE_KEYBOARD_CURRENT);}
TISInputSourceRef TISCopyCurrentKeyboardLayoutInputSource(void){return copySource(MINE_KEYBOARD_CURRENT);}
TISInputSourceRef TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void){return copySource(MINE_KEYBOARD_ASCII);}
TISInputSourceRef TISCopyInputMethodKeyboardLayoutOverride(void){return NULL;}
uint8_t LMGetKbdType(void){return MINE_KEYBOARD_UNKNOWN_TYPE;}
uint8_t LMGetKbdLast(void) {
    // Host input is exposed as a single logical keyboard with no physical
    // model identifier. Use the same default as the keyboard layout path.
    return LMGetKbdType();
}
CFTypeRef TISGetInputSourceProperty(TISInputSourceRef value,CFStringRef property){
 if(![(id)value isKindOfClass:MineTISSource.class]||!property)return NULL;MineTISSource *source=(id)value;
 if([(id)property isEqual:(id)kTISPropertyInputSourceType])return kTISTypeKeyboardLayout;
 if([(id)property isEqual:(id)kTISPropertyLocalizedName])return source->name;
 if([(id)property isEqual:(id)kTISPropertyUnicodeKeyLayoutData])return source->layout;
 if([(id)property isEqual:(id)kTISPropertyInputSourceID])return source->identifier;
 if([(id)property isEqual:(id)kTISPropertyBundleID])return CFSTR("org.mine.xkb");
 if([(id)property isEqual:(id)kTISPropertyKeyLayoutNumber])return source->number;
 if([(id)property isEqual:(id)kTISPropertyInputSourceCategory])return kTISCategoryKeyboardInputSource;
 if([(id)property isEqual:(id)kTISPropertyInputSourceIsEnabled])return kCFBooleanTrue;
 if([(id)property isEqual:(id)kTISPropertyInputSourceIsSelectCapable])return kCFBooleanFalse;
 if([(id)property isEqual:(id)kTISPropertyInputSourceIsSelected]) {
    TISInputSourceRef selected = TISCopyCurrentKeyboardInputSource();
    BOOL matches = selected == value;
    if(selected) CFRelease(selected);
    return matches ? kCFBooleanTrue : kCFBooleanFalse;
 }
 if([(id)property isEqual:(id)kTISPropertyInputSourceIsASCIICapable]&&(source->flags&MINE_KEYBOARD_ASCII_KNOWN))return source->flags&MINE_KEYBOARD_ASCII_CAPABLE?kCFBooleanTrue:kCFBooleanFalse;
 if([(id)property isEqual:(id)kTISPropertyInputSourceLanguages])return source->languages;
 return NULL;
}

CFArrayRef TISCreateInputSourceList(CFDictionaryRef filter, Boolean includeAllInstalled) {
    (void)includeAllInstalled; // Wayland supplies the enabled groups in the active keymap.
    if (filter && CFGetTypeID(filter) != CFDictionaryGetTypeID()) return NULL;
    @autoreleasepool {
        MineTISSource *selected = (id)TISCopyCurrentKeyboardInputSource();
        NSMutableArray *result = [NSMutableArray array];
        uint32_t groups = selected ? selected->groups : 0;
        NSDictionary *properties = (id)filter;
        for (uint32_t group = 0; group < groups; ++group) {
            MineTISSource *source = group == selected->group
                ? [selected retain] : (id)copySource((int32_t)group);
            if (!source) continue;
            BOOL matches = source->generation == selected->generation;
            for (NSString *key in properties) {
                CFTypeRef value = TISGetInputSourceProperty((TISInputSourceRef)source,(CFStringRef)key);
                if (!value || !CFEqual(value, properties[key])) { matches = NO; break; }
            }
            if (matches) [result addObject:source];
            [source release];
        }
        [selected release];
        return (CFArrayRef)[result copy];
    }
}

TISInputSourceRef TSMCurrentKeyboardInputSourceRefCreate(void) {
    return TISCopyCurrentKeyboardInputSource();
}

static _Thread_local uint32_t deadKeyState;
static _Thread_local uint64_t deadKeyGeneration;
static _Thread_local uint32_t deadKeyGroup;

uint32_t TSMGetDeadKeyState(void) { return deadKeyState; }
void TSMSetDeadKeyState(uint32_t value) { deadKeyState = value; }

static OSStatus translate(MineTISSource *source, uint16_t key, uint32_t modifiers, uint16_t action,
                           OptionBits options, uint32_t *state, UniCharCount capacity,
                           UniCharCount *length, UniChar *units) {
    if (!source || !source->layout) return -4;
    return UCKeyTranslate(source->layout.bytes, key, action, (modifiers >> 8) & 0xff,
                          LMGetKbdType(), options, state, capacity, length, units);
}

OSStatus TSMKeyTranslateWithInputSource(TISInputSourceRef input, uint16_t key, uint32_t modifiers,
    uint16_t action, OptionBits options, uint32_t *state, CFStringRef *result) {
    if (!result) return -50;
    *result = NULL;
    MineTISSource *source = input ? [(id)input retain] : (id)TISCopyCurrentKeyboardInputSource();
    if (source && ![source isKindOfClass:MineTISSource.class]) { [source release]; return -50; }
    UniChar units[768];
    UniCharCount length = 0;
    uint32_t current = state ? *state : 0;
    OSStatus status = translate(source,key,modifiers,action,options,&current,sizeof(units)/sizeof(*units),&length,units);
    [source release];
    if (status) return status;
    *result = CFStringCreateWithCharacters(NULL, units, length);
    if (!*result) return -108;
    if (state) *state = current;
    return 0;
}

OSStatus TSMProcessRawKeyCode(EventRef event) {
    if (GetEventClass(event) != kEventClassKeyboard) return eventNotHandledErr;
    uint32_t kind = GetEventKind(event), key, modifiers = 0;
    if (kind < kEventRawKeyDown || kind > kEventRawKeyUp) return eventNotHandledErr;
    OSStatus status = GetEventParameter(event,kEventParamKeyCode,typeUInt32,NULL,sizeof(key),NULL,&key);
    if (status) return status;
    if (key > UINT16_MAX) return -50;
    status = GetEventParameter(event,kEventParamKeyModifiers,typeUInt32,NULL,sizeof(modifiers),NULL,&modifiers);
    if (status && status != eventParameterNotFoundErr) return status;
    MineTISSource *source = (id)TISCopyCurrentKeyboardInputSource();
    uint32_t current = source && source->generation == deadKeyGeneration && source->group == deadKeyGroup
        ? deadKeyState : 0;
    uint16_t action = kind == kEventRawKeyRepeat ? kUCKeyActionAutoKey :
                      kind == kEventRawKeyUp ? kUCKeyActionUp : kUCKeyActionDown;
    UniChar units[768];
    UniCharCount length = 0;
    status = translate(source,(uint16_t)key,modifiers,action,0,&current,sizeof(units)/sizeof(*units),&length,units);
    if (!status) status = SetEventParameter(event,kEventParamKeyUnicodes,typeUnicodeText,length*sizeof(*units),units);
    if (!status) {
        deadKeyState = current;
        deadKeyGeneration = source->generation;
        deadKeyGroup = source->group;
    }
    [source release];
    return status;
}
