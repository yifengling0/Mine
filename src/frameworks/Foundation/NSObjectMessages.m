/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSMethodSignature.h>
#import <Foundation/NSInvocation.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSKeyValueCoding.h>
#import "MineKeyValue.h"
#import <Foundation/NSValue.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "MineInvocationABI.h"

extern void objc_setForwardHandler(void *, void *);
extern void mineCocoaForward(void);
#if !defined(__arm64__)
extern void mineCocoaForwardStret(void);
#endif

static void rejectMessage(id receiver, SEL command, SEL sel) {
    NSString *name = [NSString stringWithUTF8String:object_getClassName(receiver)];
    NSString *selector = [NSString stringWithUTF8String:sel ? sel_getName(sel) : "(null)"];
    NSString *reason =
        [[name stringByAppendingString:@" does not recognize "] stringByAppendingString:selector];
    mineRaise(NSInvalidArgumentException, reason);
}
static NSMethodSignature *signatureForClass(Class cls, SEL sel) {
    Method m = sel ? class_getInstanceMethod(cls, sel) : NULL;
    return m ? [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)] : nil;
}
static NSMethodSignature *signatureForReceiver(id receiver, SEL command, SEL sel) {
    return signatureForClass(object_getClass(receiver), sel);
}
static NSMethodSignature *signatureForInstance(id cls, SEL command, SEL sel) {
    return signatureForClass((Class)cls, sel);
}
static NSString *describeInstance(id receiver, SEL command) {
    return [NSString stringWithFormat:@"<%s: %p>", object_getClassName(receiver), (void *)receiver];
}
static NSString *describeClass(id receiver, SEL command) {
    return NSStringFromClass((Class)receiver);
}
static NSString *instanceClassName(id receiver, SEL command) {
    return NSStringFromClass([receiver class]);
}
#if !defined(__arm64__)
typedef struct {
    uint64_t integers[6],originalRAX,padding;
    unsigned char vectors[8][16];
    uint64_t integerResult[2];unsigned char vectorResult[2][16];
} MineForwardFrame;
_Static_assert(offsetof(MineForwardFrame,integerResult)==192,"Forward assembly register layout");
#else
typedef struct MineInvocationFrame MineForwardFrame;
#endif

static BOOL optionalUIMessage(id receiver, Class cls, SEL selector, MineForwardFrame *frame, BOOL stret) {
    const char *setting = getenv("MINE_OBJC_COMPAT_FALLBACK");
    if (!selector || stret || !setting || strcmp(setting, "1") || class_isMetaClass(cls)) return NO;

    // Calls reach here without a method signature. Admit only named, reviewed
    // scalar contracts. Selector spelling alone cannot determine the return ABI.
    static const char *const selectors[] = {
        "accessibilityFocusedUIElement", "isAccessibilityRequired", "setAccessibilityRequired:",
    };
    const char *name = sel_getName(selector);
    unsigned entry = 0;
    while (entry < sizeof(selectors) / sizeof(*selectors) && strcmp(name, selectors[entry])) ++entry;
    if (entry == sizeof(selectors) / sizeof(*selectors)) return NO;
    BOOL ui = NO;
    for (Class base = cls; base; base = class_getSuperclass(base)) {
        const char *type = class_getName(base);
        if (!strcmp(type, "NSView") || !strcmp(type, "NSWindow") ||
            !strcmp(type, "NSCell") || !strcmp(type, "NSAccessibilityElement")) {
            ui = YES;
            break;
        }
    }
    if (!ui || method_getImplementation(class_getInstanceMethod(cls, @selector(doesNotRecognizeSelector:))) !=
               (IMP)rejectMessage) return NO;

    static char requiredKey;
    if (entry == 2)
        objc_setAssociatedObject(receiver, &requiredKey, frame->integers[2] & 0xff ? @YES : nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    memset(frame->integerResult, 0, sizeof(frame->integerResult));
    memset(frame->vectorResult, 0, sizeof(frame->vectorResult));
    if (entry == 1) frame->integerResult[0] = objc_getAssociatedObject(receiver, &requiredKey) != nil;
    static unsigned logged;
    unsigned bit = 1U << entry;
    if (!(__atomic_fetch_or(&logged, bit, __ATOMIC_RELAXED) & bit))
        fprintf(stderr, "mine: optional Objective-C message %s on %s\n", name, class_getName(cls));
    return YES;
}

__attribute__((visibility("hidden"))) id mineCocoaDispatch(id receiver, SEL selector, MineForwardFrame *frame,
                                                            const void *stack, BOOL stret) {
    Class cls = object_getClass(receiver);
    Class observedBase=Nil;
    NSString *observedKey=mineObservedSetterKey(receiver,selector,&observedBase);
    SEL alternate = @selector(forwardingTargetForSelector:);
    if (!observedKey && selector != alternate && class_getInstanceMethod(cls, alternate)) {
        id target = ((id (*)(id, SEL, SEL))objc_msgSend)(receiver, alternate, selector);
        if (target && target != receiver)
            return target;
    }
    SEL signatureSelector=@selector(methodSignatureForSelector:),forward=@selector(forwardInvocation:);
    if(selector!=signatureSelector && selector!=forward && class_getInstanceMethod(cls,signatureSelector) && class_getInstanceMethod(cls,forward)) {
        NSMethodSignature *signature=observedKey ? signatureForClass(observedBase,selector) :
            ((id(*)(id,SEL,SEL))objc_msgSend)(receiver,signatureSelector,selector);
        if(signature) {
            MineABIShape returned = mineABIClassify(signature.methodReturnType);
            MineABICursor cursor = {0};
            void *destination = NULL;
#if defined(__arm64__)
            if (returned.memory) destination = (void *)(uintptr_t)frame->indirectResult;
#else
            if (returned.x87) mineRaise(NSInvalidArgumentException, @"Invocation forwarding x87 returns are not implemented");
            if ((BOOL)returned.memory != stret)
                mineRaise(NSInvalidArgumentException, @"Forwarded return convention does not match method signature");
            if (stret) destination = (void *)(uintptr_t)frame->integers[cursor.integers++];
#endif
            NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
            for (NSUInteger index = 0; index < signature.numberOfArguments; ++index) {
                MineABIShape shape = mineABIClassify([signature getArgumentTypeAtIndex:index]);
#if defined(__arm64__)
                BOOL indirect = shape.memory;
                shape = mineABIArgument(shape);
#endif
                unsigned char argument[sizeof(frame->vectorResult)] = {0};
                const void *bytes = argument;
                if (mineABIInRegisters(shape, &cursor)) {
                    mineABIUnpackWords(shape, argument, frame->integers, frame->vectors, &cursor);
                } else {
                    bytes = (const char *)stack + mineABIStackOffset(shape, &cursor);
                }
#if defined(__arm64__)
                if (indirect) memcpy(&bytes, bytes, sizeof(bytes));
#endif
                [invocation setArgument:(void *)bytes atIndex:index];
            }
            if (observedKey) mineInvokeObservedSetter(invocation,observedBase,observedKey);
            else ((void(*)(id,SEL,id))objc_msgSend)(receiver,forward,invocation);
            memset(frame->integerResult, 0, sizeof(frame->integerResult));
            memset(frame->vectorResult, 0, sizeof(frame->vectorResult));
            if (returned.memory) {
                [invocation getReturnValue:destination];
#if !defined(__arm64__)
                frame->integerResult[0] = (uintptr_t)destination;
#endif
            } else if (returned.size) {
                unsigned char value[sizeof(frame->vectorResult)] = {0};
                [invocation getReturnValue:value];
                MineABICursor output = {0};
                mineABIPackWords(returned, value, frame->integerResult, frame->vectorResult, &output);
            }
            return nil;
        }
    }
    if (!observedKey && optionalUIMessage(receiver, cls, selector, frame, stret)) return nil;
    SEL reject = @selector(doesNotRecognizeSelector:);
    if (selector != reject && class_getInstanceMethod(cls, reject))
        ((void (*)(id, SEL, SEL))objc_msgSend)(receiver, reject, selector);
    rejectMessage(receiver, reject, selector);
    __builtin_unreachable();
}
static void rejectInvocation(id receiver,SEL command,NSInvocation *invocation) {
    ((void(*)(id,SEL,SEL))objc_msgSend)(receiver,@selector(doesNotRecognizeSelector:),invocation.selector);
}

/* objc4 leaves Cocoa forwarding, signatures, and descriptions to a framework. */
@interface MineCocoaMessaging : NSObject
@end
static void mutation(id collection) {
    mineRaise(NSGenericException, @"Collection changed during enumeration");
}
static void replace(Class cls, SEL name, IMP imp) {
    Method old = class_getInstanceMethod(cls, name);
    class_replaceMethod(cls, name, imp, method_getTypeEncoding(old));
}
@implementation MineCocoaMessaging
+ (void)load {
    Class root = objc_getClass("NSObject"), meta = object_getClass(root);
    replace(root, @selector(doesNotRecognizeSelector:), (IMP)rejectMessage);
    replace(meta, @selector(doesNotRecognizeSelector:), (IMP)rejectMessage);
    replace(root, @selector(methodSignatureForSelector:), (IMP)signatureForReceiver);
    replace(meta, @selector(methodSignatureForSelector:), (IMP)signatureForReceiver);
    replace(meta, @selector(instanceMethodSignatureForSelector:), (IMP)signatureForInstance);
    replace(root, @selector(description), (IMP)describeInstance);
    replace(meta, @selector(description), (IMP)describeClass);
    class_addMethod(root, @selector(className), (IMP)instanceClassName, "@@:");
    class_replaceMethod(root,@selector(forwardInvocation:),(IMP)rejectInvocation,"v@:@");
    class_replaceMethod(meta,@selector(forwardInvocation:),(IMP)rejectInvocation,"v@:@");
#if defined(__arm64__)
    objc_setForwardHandler((void *)mineCocoaForward, (void *)mineCocoaForward);
#else
    objc_setForwardHandler((void *)mineCocoaForward, (void *)mineCocoaForwardStret);
#endif
    objc_setEnumerationMutationHandler(mutation);
}
@end
