/* SPDX-License-Identifier: MIT -- shared constraint/anchor model; AppKit supplies its real solver. */
#import <Foundation/Foundation.h>
#import "FoundationPrivate.h"
#import "MineLayoutPrivate.h"
#include <math.h>
static const MineLayoutCallbacks *layoutCallbacks;
void mine_layout_set_callbacks(const MineLayoutCallbacks *callbacks) {
    __atomic_store_n(&layoutCallbacks,callbacks,__ATOMIC_RELEASE);
}
const MineLayoutCallbacks *mine_layout_callbacks(void) {
    return __atomic_load_n(&layoutCallbacks,__ATOMIC_ACQUIRE);
}
BOOL mine_layout_valid_item(id item) {
    const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
    if (!callbacks || !callbacks->validItem)
        mineRaise(NSInternalInconsistencyException,@"A platform layout item provider is unavailable");
    return callbacks->validItem(item);
}
id mine_layout_parent_item(id item) {
    const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
    if (!callbacks || !callbacks->parentItem)
        mineRaise(NSInternalInconsistencyException,@"A platform layout item provider is unavailable");
    return callbacks->parentItem(item);
}
static BOOL dimension(NSLayoutAttribute a) {
    return a == NSLayoutAttributeWidth || a == NSLayoutAttributeHeight;
}
static BOOL horizontal(NSLayoutAttribute a) {
    return a == NSLayoutAttributeLeft || a == NSLayoutAttributeRight ||
           a == NSLayoutAttributeLeading || a == NSLayoutAttributeTrailing ||
           a == NSLayoutAttributeCenterX;
}
@implementation NSLayoutConstraint
@synthesize firstAttribute = _firstAttribute, secondAttribute = _secondAttribute,
            relation = _relation, multiplier = _multiplier, constant = _constant,
            priority = _priority, identifier = _identifier;
- (instancetype)animator {
    const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
    if (!callbacks || !callbacks->animator) mineRaise(NSInternalInconsistencyException,@"A layout animation provider is unavailable");
    return callbacks->animator(self);
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super init])){
        id first=[coder decodeObjectForKey:@"NSFirstItem"],second=[coder decodeObjectForKey:@"NSSecondItem"];
        NSInteger a=[coder decodeIntegerForKey:[coder containsValueForKey:@"NSFirstAttributeV2"] ? @"NSFirstAttributeV2" : @"NSFirstAttribute"];
        NSInteger b=[coder decodeIntegerForKey:[coder containsValueForKey:@"NSSecondAttributeV2"] ? @"NSSecondAttributeV2" : @"NSSecondAttribute"];
        CGFloat multiplier=[coder containsValueForKey:@"NSMultiplier"] ? [coder decodeDoubleForKey:@"NSMultiplier"] : 1;
        CGFloat constant=[coder decodeDoubleForKey:[coder containsValueForKey:@"NSConstantV2"] ? @"NSConstantV2" : @"NSConstant"];
        _symbolicConstant=[[coder decodeObjectForKey:@"NSSymbolicConstant"] copy];
        NSLayoutConstraint *decoded=[NSLayoutConstraint constraintWithItem:first attribute:a relatedBy:[coder decodeIntegerForKey:@"NSRelation"]
            toItem:second attribute:b multiplier:multiplier constant:constant];
        _first=first;_second=second;_firstAttribute=decoded.firstAttribute;_secondAttribute=decoded.secondAttribute;
        _relation=decoded.relation;_multiplier=multiplier;_constant=constant;_priority=NSLayoutPriorityRequired;
        if([coder containsValueForKey:@"NSPriority"])self.priority=[coder decodeFloatForKey:@"NSPriority"];
        self.identifier=[coder decodeObjectForKey:@"NSIdentifier"];
    }return self;
}
- (id)firstItem {
    return _first;
}
- (id)secondItem {
    return _second;
}
+ (instancetype)constraintWithItem:(id)a
                         attribute:(NSInteger)attribute
                         relatedBy:(NSInteger)relation
                            toItem:(id)b
                         attribute:(NSInteger)other
                        multiplier:(CGFloat)m
                          constant:(CGFloat)constant {
    if (!b)
        other = NSLayoutAttributeNotAnAttribute;
    if (!mine_layout_valid_item(a) || (b && !mine_layout_valid_item(b)) ||
        attribute < 1 || attribute > 12 || relation < -1 || relation > 1 || !isfinite(m) ||
        !isfinite(constant) ||
        (b ? (other < 1 || other > 12) : !dimension(attribute)) ||
        (b && (dimension(attribute) != dimension(other) ||
               (!dimension(attribute) && horizontal(attribute) != horizontal(other)))))
        mineRaise(NSInvalidArgumentException, @"Invalid layout constraint");
    NSLayoutConstraint *c = [[[self alloc] init] autorelease];
    c->_first = a;
    c->_second = b;
    c->_firstAttribute = attribute;
    c->_secondAttribute = other;
    c->_relation = relation;
    c->_multiplier = m;
    c->_constant = constant;
    c->_priority = NSLayoutPriorityRequired;
    return c;
}
- (void)setConstant:(CGFloat)v {
    if (!isfinite(v))
        mineRaise(NSInvalidArgumentException, @"Invalid constraint constant");
    if (!_symbolicConstant && _constant == v)
        return;
    [_symbolicConstant release];
    _symbolicConstant = nil;
    _constant = v;
    if (_installed) {
        const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
        if (!callbacks || !callbacks->didChange) mineRaise(NSInternalInconsistencyException,@"An active layout provider is unavailable");
        callbacks->didChange(self);
    }
}
- (CGFloat)constant {
    if (!_symbolicConstant) return _constant;
    const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
    if (!callbacks || !callbacks->symbolicConstant)
        mineRaise(NSInternalInconsistencyException,@"A symbolic layout provider is unavailable");
    return callbacks->symbolicConstant(self,_symbolicConstant);
}
- (void)setPriority:(float)p {
    if (!(p > 0 && p <= 1000))
        mineRaise(NSInvalidArgumentException, @"Invalid constraint priority");
    if (_priority == p)
        return;
    _priority = p;
    if (_installed) {
        const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
        if (!callbacks || !callbacks->didChange) mineRaise(NSInternalInconsistencyException,@"An active layout provider is unavailable");
        callbacks->didChange(self);
    }
}
- (float)priority {
    return _priority;
}
- (BOOL)isActive {
    return _installed != nil;
}
- (void)setActive:(BOOL)value {
    if (!value && !_installed) return;
    if (value && _installed) return;
    const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
    if (!callbacks || !callbacks->setActive)
        mineRaise(NSInternalInconsistencyException,@"A platform layout provider is unavailable");
    callbacks->setActive(self,value);
}
+ (void)activateConstraints:(NSArray *)list {
    for (NSLayoutConstraint *c in list) {
        if (![c isKindOfClass:NSLayoutConstraint.class])
            mineRaise(NSInvalidArgumentException, @"Expected a layout constraint");
        const MineLayoutCallbacks *callbacks = mine_layout_callbacks();
        if (!callbacks || !callbacks->owner) mineRaise(NSInternalInconsistencyException,@"A platform layout provider is unavailable");
        callbacks->owner(c);
    }
    for (NSLayoutConstraint *c in list)
        c.active = YES;
}
+ (void)deactivateConstraints:(NSArray *)list {
    for (NSLayoutConstraint *c in list)
        c.active = NO;
}
- (void)dealloc {
    [_symbolicConstant release];
    [_identifier release];
    [super dealloc];
}
@end
@implementation NSLayoutAnchor
- (NSLayoutConstraint *)mineRelated:(NSInteger)relation
                             anchor:(NSLayoutAnchor *)other
                         multiplier:(CGFloat)m
                           constant:(CGFloat)c {
    return [NSLayoutConstraint
        constraintWithItem:_view
                 attribute:_attribute
                 relatedBy:relation
                    toItem:other ? other->_view : nil
                 attribute:other ? other->_attribute : NSLayoutAttributeNotAnAttribute
                multiplier:m
                  constant:c];
}
#define RELATION(name, rel)                                                                        \
    -(NSLayoutConstraint *)name : (NSLayoutAnchor *)other {                                        \
        return [self name:other constant:0];                                                       \
    }                                                                                              \
    -(NSLayoutConstraint *)name : (NSLayoutAnchor *)other constant : (CGFloat)c {                  \
        return [self mineRelated:rel anchor:other multiplier:1 constant:c];                        \
    }
RELATION(constraintEqualToAnchor, 0)
RELATION(constraintGreaterThanOrEqualToAnchor, 1)
RELATION(constraintLessThanOrEqualToAnchor, -1)
@end
@implementation NSLayoutXAxisAnchor
- (NSLayoutConstraint *)constraintEqualToSystemSpacingAfterAnchor:(NSLayoutXAxisAnchor *)anchor multiplier:(CGFloat)m {
    return [self mineRelated:0 anchor:anchor multiplier:1 constant:8.0 * m];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToSystemSpacingAfterAnchor:(NSLayoutXAxisAnchor *)anchor multiplier:(CGFloat)m {
    return [self mineRelated:1 anchor:anchor multiplier:1 constant:8.0 * m];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToSystemSpacingAfterAnchor:(NSLayoutXAxisAnchor *)anchor multiplier:(CGFloat)m {
    return [self mineRelated:-1 anchor:anchor multiplier:1 constant:8.0 * m];
}
@end
@implementation NSLayoutYAxisAnchor
- (NSLayoutConstraint *)constraintEqualToSystemSpacingBelowAnchor:(NSLayoutYAxisAnchor *)anchor multiplier:(CGFloat)m {
    return [self mineRelated:0 anchor:anchor multiplier:1 constant:8.0 * m];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToSystemSpacingBelowAnchor:(NSLayoutYAxisAnchor *)anchor multiplier:(CGFloat)m {
    return [self mineRelated:1 anchor:anchor multiplier:1 constant:8.0 * m];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToSystemSpacingBelowAnchor:(NSLayoutYAxisAnchor *)anchor multiplier:(CGFloat)m {
    return [self mineRelated:-1 anchor:anchor multiplier:1 constant:8.0 * m];
}
@end
@implementation NSLayoutDimension
#define DIM(dimensionMethod, constantMethod, rel)                                                  \
    -(NSLayoutConstraint *)constantMethod : (CGFloat)c {                                           \
        return [self mineRelated:rel anchor:nil multiplier:1 constant:c];                          \
    }                                                                                              \
    -(NSLayoutConstraint *)dimensionMethod : (NSLayoutDimension *)other multiplier : (CGFloat)m {  \
        return [self mineRelated:rel anchor:other multiplier:m constant:0];                        \
    }                                                                                              \
    -(NSLayoutConstraint *)dimensionMethod : (NSLayoutDimension *)other                            \
                                multiplier : (CGFloat)m                                            \
                                  constant : (CGFloat)c {                                          \
        return [self mineRelated:rel anchor:other multiplier:m constant:c];                        \
    }
DIM(constraintEqualToAnchor, constraintEqualToConstant, 0)
DIM(constraintLessThanOrEqualToAnchor, constraintLessThanOrEqualToConstant, -1)
DIM(constraintGreaterThanOrEqualToAnchor, constraintGreaterThanOrEqualToConstant, 1)
#undef DIM
@end

id mine_layout_installed_owner(NSLayoutConstraint *constraint) { return constraint->_installed; }
void mine_layout_set_installed_owner(NSLayoutConstraint *constraint,id owner) { constraint->_installed=owner; }
NSLayoutAnchor *mine_layout_create_anchor(id item,NSLayoutAttribute attribute) {
    Class cls=dimension(attribute) ? NSLayoutDimension.class : horizontal(attribute) ? NSLayoutXAxisAnchor.class : NSLayoutYAxisAnchor.class;
    NSLayoutAnchor *anchor=[[[cls alloc]init]autorelease];anchor->_view=item;anchor->_attribute=attribute;return anchor;
}

NSDictionary *_NSDictionaryOfVariableBindings(NSString *names,id firstValue,...) {
    if (![names isKindOfClass:NSString.class]) mineRaise(NSInvalidArgumentException,@"Variable bindings require a name string");
    NSArray *keys=[names componentsSeparatedByString:@","];
    NSMutableDictionary *dictionary=[NSMutableDictionary dictionary];
    va_list values;va_start(values,firstValue);
    @try {
        for(NSUInteger index=0;index<keys.count;++index) {
            NSString *key=[keys[index] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!key.length) mineRaise(NSInvalidArgumentException,@"A variable binding has no name");
            id value=index ? va_arg(values,id) : firstValue;
            if (!value) mineRaise(NSInvalidArgumentException,@"A variable binding has a nil value");
            dictionary[key]=value;
        }
    } @finally { va_end(values); }
    return [[dictionary copy]autorelease];
}
