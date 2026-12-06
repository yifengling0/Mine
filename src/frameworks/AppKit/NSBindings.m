/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <Foundation/NSValueTransformer.h>
#import <objc/runtime.h>

NSBindingName const NSValueBinding = @"value", NSEnabledBinding = @"enabled",
                    NSHiddenBinding = @"hidden", NSTitleBinding = @"title",
                    NSContentBinding = @"content", NSSelectionIndexesBinding = @"selectionIndexes";
NSBindingName const NSContentArrayBinding=@"contentArray", NSContentObjectsBinding=@"contentObjects",
    NSContentValuesBinding=@"contentValues", NSFilterPredicateBinding=@"filterPredicate",
    NSInitialValueBinding=@"initialValue", NSMaxValueBinding=@"maxValue", NSMinValueBinding=@"minValue",
    NSPredicateBinding=@"predicate", NSSelectedObjectBinding=@"selectedObject";
NSBindingInfoKey const NSObservedObjectKey = @"NSObservedObject",
                       NSObservedKeyPathKey = @"NSObservedKeyPath", NSOptionsKey = @"NSOptions";
NSBindingOption const NSValueTransformerNameBindingOption = @"NSValueTransformerName",
                      NSValueTransformerBindingOption = @"NSValueTransformer",
                      NSNullPlaceholderBindingOption = @"NSNullPlaceholder",
                      NSContinuouslyUpdatesValueBindingOption = @"NSContinuouslyUpdatesValue";
NSBindingOption const NSAllowsEditingMultipleValuesSelectionBindingOption=@"NSAllowsEditingMultipleValuesSelection",
    NSConditionallySetsEditableBindingOption=@"NSConditionallySetsEditable", NSConditionallySetsEnabledBindingOption=@"NSConditionallySetsEnabled",
    NSMultipleValuesPlaceholderBindingOption=@"NSMultipleValuesPlaceholder", NSNoSelectionPlaceholderBindingOption=@"NSNoSelectionPlaceholder",
    NSNotApplicablePlaceholderBindingOption=@"NSNotApplicablePlaceholder", NSPredicateFormatBindingOption=@"NSPredicateFormat",
    NSRaisesForNotApplicableKeysBindingOption=@"NSRaisesForNotApplicableKeys", NSSelectsAllWhenSettingContentBindingOption=@"NSSelectsAllWhenSettingContent",
    NSValidatesImmediatelyBindingOption=@"NSValidatesImmediately";

@interface NSBindingSelectionMarker : NSObject <NSCopying>
@end
@implementation NSBindingSelectionMarker
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end
@interface MineControllerMarker : NSBindingSelectionMarker
@end
extern char markerClass __asm__("_OBJC_CLASS_$_MineControllerMarker");
static const struct { void *isa; NSString *name; } multiple={&markerClass,@"NSMultipleValuesMarker"},
    unselected={&markerClass,@"NSNoSelectionMarker"}, unavailable={&markerClass,@"NSNotApplicableMarker"};
id const NSMultipleValuesMarker=(id)&multiple, NSNoSelectionMarker=(id)&unselected, NSNotApplicableMarker=(id)&unavailable;
@implementation MineControllerMarker
- (NSString *)description {
    if (self==NSMultipleValuesMarker) return multiple.name;
    if (self==NSNoSelectionMarker) return unselected.name;
    return unavailable.name;
}
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }
- (BOOL)allowsWeakReference { return YES; }
- (BOOL)retainWeakReference { return YES; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
BOOL NSIsControllerMarker(id object) {
    return object==NSMultipleValuesMarker || object==NSNoSelectionMarker || object==NSNotApplicableMarker;
}

@interface NSObject (MineBindingValidation)
- (BOOL)validateValue:(id *)value forKey:(NSString *)key error:(NSError **)error;
@end
static char bindingsKey, exposedKey, modelChanged, viewChanged;
static NSString *booleanBindingProperty(NSString *name) {
    for (NSString *base in @[@"enabled",@"hidden",@"editable"]) {
        if ([name isEqual:base]) return base;
        if (![name hasPrefix:base] || name.length==base.length) continue;
        NSUInteger suffix=0;
        for (NSUInteger i=base.length;i<name.length;++i) {
            unichar digit=[name characterAtIndex:i];
            if (digit<'0' || digit>'9' || (i==base.length && digit=='0') || suffix>NSUIntegerMax/10) return nil;
            suffix=suffix*10+(digit-'0');
        }
        if (suffix>=2) return base;
    }
    return nil;
}
@interface MineBinding : NSObject {
  @public
    __weak id destination;
    id model;
    NSString *property, *path;
    NSDictionary *options;
    NSValueTransformer *transformer;
    BOOL observingModel, observingView, observingEdits, updating, selectionEditable;
    BOOL booleanBinding, hasBooleanValue, booleanValue;
}
- (void)disconnect;
@end
static void updateBooleanBindings(id view,NSString *property,MineBinding *pending) {
    BOOL isOr=[property isEqual:@"hidden"],value=!isOr,found=NO;
    NSDictionary *bindings=objc_getAssociatedObject(view,&bindingsKey);
    for (MineBinding *binding in bindings.allValues) {
        if (binding==pending || !binding->booleanBinding || !binding->hasBooleanValue || ![binding->property isEqual:property]) continue;
        found=YES;value=isOr ? value||binding->booleanValue : value&&binding->booleanValue;
    }
    if (pending && pending->hasBooleanValue) {
        found=YES;value=isOr ? value||pending->booleanValue : value&&pending->booleanValue;
    }
    if (found) [view setValue:@(value) forKey:property];
}
@implementation MineBinding
- (id)displayValue:(id)value inView:(id)view {
    BOOL multipleValues=value==NSMultipleValuesMarker;
    selectionEditable=!NSIsControllerMarker(value) || (multipleValues && [options[NSAllowsEditingMultipleValuesSelectionBindingOption] boolValue]);
    if ([options[NSConditionallySetsEditableBindingOption] boolValue] && [view respondsToSelector:@selector(setEditable:)])
        [(NSTextField *)view setEditable:selectionEditable];
    if ([options[NSConditionallySetsEnabledBindingOption] boolValue] && [view respondsToSelector:@selector(setEnabled:)])
        [(NSControl *)view setEnabled:selectionEditable];
    if (value==NSNotApplicableMarker && [options[NSRaisesForNotApplicableKeysBindingOption] boolValue])
        mineRaise(NSInvalidArgumentException,@"The binding key is unavailable for the selected objects");
    if (multipleValues) return options[NSMultipleValuesPlaceholderBindingOption];
    if (value==NSNoSelectionMarker) return options[NSNoSelectionPlaceholderBindingOption];
    if (value==NSNotApplicableMarker) return options[NSNotApplicablePlaceholderBindingOption];
    if (transformer) value=[transformer transformedValue:value];
    if (value && [options[NSPredicateFormatBindingOption] isKindOfClass:NSString.class] &&
        [property isEqual:NSPredicateBinding])
        value=[NSPredicate predicateWithFormat:options[NSPredicateFormatBindingOption] argumentArray:@[value]];
    return value?:options[NSNullPlaceholderBindingOption];
}
- (void)edited:(NSNotification *)notice {
    @synchronized(self) {
        NSTextField *view = destination;
        if (updating || !view || !view.editable) return;
        NSText *editor = view.currentEditor;
        if (!editor) return;
        id value = editor.string;
        if (view.formatter && ![view.formatter getObjectValue:&value
                                                   forString:editor.string
                                            errorDescription:NULL]) return;
        if (![[view valueForKey:property] isEqual:value])
            [view setValue:value forKey:property];
    }
}
- (void)observeValueForKeyPath:(NSString *)key
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    @synchronized(self) {
        if (updating)
            return;
        updating = YES;
        @try {
            id view = destination;
            if (!view)
                return;
            if (context == &modelChanged) {
                id value = [model valueForKeyPath:path];
                id displayed=[self displayValue:value inView:view];
                if (!displayed && [view isKindOfClass:NSMenuItem.class] && [property isEqual:@"state"])
                    displayed=@0;
                if (booleanBinding) {
                    booleanValue=displayed && displayed!=NSNull.null && [displayed boolValue];hasBooleanValue=YES;
                    updateBooleanBindings(view,property,self);
                } else [view setValue:displayed forKey:property];
                if ([options[NSSelectsAllWhenSettingContentBindingOption] boolValue] &&
                    [view respondsToSelector:@selector(selectText:)]) [(NSTextField *)view selectText:self];
            } else if (context == &viewChanged) {
                if (!selectionEditable) return;
                id value = [view valueForKey:property];
                if (transformer)
                    value = [transformer reverseTransformedValue:value];
                if ([options[NSValidatesImmediatelyBindingOption] boolValue]) {
                    NSRange dot=[path rangeOfString:@"." options:NSBackwardsSearch];
                    id owner=dot.location==NSNotFound?model:[model valueForKeyPath:[path substringToIndex:dot.location]];
                    NSString *key=dot.location==NSNotFound?path:[path substringFromIndex:dot.location+1];
                    if ([owner respondsToSelector:@selector(validateValue:forKey:error:)] &&
                        ![owner validateValue:&value forKey:key error:NULL]) return;
                }
                [model setValue:value forKeyPath:path];
            }
        } @finally {
            updating = NO;
        }
    }
}
- (void)disconnect {
    if (observingEdits) {
        observingEdits = NO;
        [NSNotificationCenter.defaultCenter removeObserver:self
                                                      name:NSControlTextDidChangeNotification
                                                    object:destination];
    }
    if (observingModel) {
        observingModel = NO;
        [model removeObserver:self forKeyPath:path context:&modelChanged];
    }
    if (observingView) {
        observingView = NO;
        [destination removeObserver:self forKeyPath:property context:&viewChanged];
    }
}
- (void)dealloc {
    [model release];
    [property release];
    [path release];
    [options release];
    [transformer release];
    [super dealloc];
}
@end
@implementation NSObject (NSKeyValueBindingCreation)
+ (void)exposeBinding:(NSString *)name {
    if (!name)
        mineRaise(NSInvalidArgumentException, @"Missing binding name");
    @synchronized(self) {
        NSMutableSet *set = objc_getAssociatedObject(self, &exposedKey);
        if (!set) {
            set = [NSMutableSet set];
            objc_setAssociatedObject(self, &exposedKey, set, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [set addObject:name];
    }
}
- (NSArray *)exposedBindings {
    NSMutableSet *names = [NSMutableSet set];
    for (Class c = [self class]; c; c = class_getSuperclass(c))
        @synchronized(c) {
            NSSet *part = objc_getAssociatedObject(c, &exposedKey);
            if (part)
                [names unionSet:part];
        }
    NSDictionary *bindings=objc_getAssociatedObject(self,&bindingsKey);
    for (NSString *name in bindings) {
        MineBinding *binding=bindings[name];
        if (!binding->booleanBinding) continue;
        [names addObject:binding->property];
        [names addObject:name];
        NSUInteger number=[name isEqual:binding->property] ? 1 : [[name substringFromIndex:binding->property.length] integerValue];
        if (number<NSUIntegerMax) [names addObject:[NSString stringWithFormat:@"%@%lu",binding->property,(unsigned long)(number+1)]];
    }
    return names.allObjects;
}
- (void)bind:(NSString *)name
       toObject:(id)source
    withKeyPath:(NSString *)path
        options:(NSDictionary *)opts {
    if (!name.length || !source || !path.length)
        mineRaise(NSInvalidArgumentException,
                  @"Binding requires a source, a key path and a destination property");
    [self unbind:name];
    MineBinding *b = [[MineBinding new] autorelease];
    b->destination = self;
    b->model = [source retain];
    b->path = [path copy];
    b->options = [(opts ?: @{}) copy];
    NSString *booleanProperty=booleanBindingProperty(name);
    b->booleanBinding=booleanProperty!=nil;
    NSString *property=booleanProperty ?: name;
    if ([name isEqual:NSValueBinding]) {
        if ([self isKindOfClass:NSMenuItem.class]) property=@"state";
        else if ([self respondsToSelector:@selector(setObjectValue:)]) property=@"objectValue";
    }
    if ([name isEqual:NSSelectedIndexBinding] && [self isKindOfClass:NSMatrix.class]) property=@"mineBindingSelectedIndex";
    if ([name isEqual:NSSelectedTagBinding] &&
        [self respondsToSelector:NSSelectorFromString(@"setMineBindingSelectedTag:")]) property=@"mineBindingSelectedTag";
    b->property=[property copy];
    b->transformer =
        [(opts[NSValueTransformerBindingOption]
              ?: [NSValueTransformer
                     valueTransformerForName:opts[NSValueTransformerNameBindingOption]]) retain];
    @try {
        [source addObserver:b
                 forKeyPath:path
                    options:NSKeyValueObservingOptionInitial
                    context:&modelChanged];
        b->observingModel = YES;
        if (!b->booleanBinding && (!b->transformer || [[b->transformer class] allowsReverseTransformation])) {
            [self addObserver:b forKeyPath:b->property options:0 context:&viewChanged];
            b->observingView = YES;
        }
        if (b->observingView && [name isEqual:NSValueBinding] &&
            [self isKindOfClass:NSTextField.class] &&
            [opts[NSContinuouslyUpdatesValueBindingOption] boolValue]) {
            [NSNotificationCenter.defaultCenter addObserver:b selector:@selector(edited:)
                                                      name:NSControlTextDidChangeNotification object:self];
            b->observingEdits = YES;
        }
        NSMutableDictionary *bindings = objc_getAssociatedObject(self, &bindingsKey);
        if (!bindings) {
            bindings = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(self, &bindingsKey, bindings,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        bindings[name] = b;
    } @catch (id error) {
        [b disconnect];
        @throw;
    }
}
- (void)unbind:(NSString *)name {
    NSMutableDictionary *bindings = objc_getAssociatedObject(self, &bindingsKey);
    MineBinding *b = [bindings[name] retain];
    @try {
        [b disconnect];
        [bindings removeObjectForKey:name];
        if (b && b->booleanBinding) updateBooleanBindings(self,b->property,nil);
    } @finally {
        [b release];
    }
}
- (NSDictionary *)infoForBinding:(NSString *)name {
    NSDictionary *bindings = objc_getAssociatedObject(self, &bindingsKey);
    MineBinding *b = bindings[name];
    return b ? @{
        NSObservedObjectKey : b->model,
        NSObservedKeyPathKey : b->path,
        NSOptionsKey : b->options
    }
             : nil;
}
@end
