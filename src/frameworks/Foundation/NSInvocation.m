/* SPDX-License-Identifier: MIT -- Darwin scalar and C-record method invocation. */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#include <Block.h>
#include <string.h>
#import "MineInvocationABI.h"
#import "MineInvocationFrame.h"
static const char *unqualified(const char *type) { while(*type && strchr("rnNoORV",*type))++type;return type; }
static BOOL objectReceiver(const char *type) {
    char code = *unqualified(type);
    return code == '@' || code == '#';
}
@implementation NSInvocation {
    NSMethodSignature *_methodSignature;
    NSMutableArray *_arguments;
    NSMutableData *_result;
    NSMutableDictionary *_keepers;
    BOOL _argumentsRetained;
}
- (instancetype)mineInitWithSignature:(NSMethodSignature *)signature {
    if((self=[super init])){
        if(!signature || signature.numberOfArguments<2 || !objectReceiver([signature getArgumentTypeAtIndex:0]) ||
            *unqualified([signature getArgumentTypeAtIndex:1])!=':'){
            [self release];mineRaise(NSInvalidArgumentException,@"Invocation requires a method signature");
        }
        _methodSignature=[signature retain];_arguments=[NSMutableArray new];
        for(NSUInteger i=0;i<signature.numberOfArguments;++i){
            NSUInteger size;NSGetSizeAndAlignment([signature getArgumentTypeAtIndex:i],&size,NULL);
            [_arguments addObject:[NSMutableData dataWithLength:size]];
        }
        _result=[[NSMutableData alloc] initWithLength:signature.methodReturnLength];
    }return self;
}
+ (NSInvocation *)invocationWithMethodSignature:(NSMethodSignature *)signature {
    return [[[self alloc] mineInitWithSignature:signature] autorelease];
}
- (NSMutableData *)mineArgument:(NSInteger)index {
    if(index<0 || (NSUInteger)index>=_arguments.count)mineRaise(NSInvalidArgumentException,@"No such invocation argument");
    return _arguments[index];
}
- (void)mineKeepArgument:(NSUInteger)index {
    NSMutableData *data=[self mineArgument:index];
    const char *type=unqualified([_methodSignature getArgumentTypeAtIndex:index]);
    id keeper=nil;BOOL block=NO;
    if(*type=='@' || *type=='#'){
        memcpy(&keeper,data.bytes,sizeof(keeper));
        if(*type=='@' && type[1]=='?' && keeper){keeper=Block_copy(keeper);block=YES;memcpy(data.mutableBytes,&keeper,sizeof(keeper));}
    }else if(*type=='*'){
        const char *value=NULL;memcpy(&value,data.bytes,sizeof(value));
        if(value){keeper=[NSData dataWithBytes:value length:strlen(value)+1];const void *copy=[keeper bytes];memcpy(data.mutableBytes,&copy,sizeof(copy));}
    }
    if(keeper)_keepers[@(index)]=keeper;else [_keepers removeObjectForKey:@(index)];
    if(block)Block_release(keeper);
}
- (void)setArgument:(void *)argument atIndex:(NSInteger)index {
    NSMutableData *data=[self mineArgument:index];
    if(!argument && data.length)mineRaise(NSInvalidArgumentException,@"Missing invocation argument bytes");
    // Keep the old owner alive until a replacement object or C string is retained/copied.
    id old=[_keepers[@(index)] retain];
    @try { memcpy(data.mutableBytes,argument,data.length);if(_argumentsRetained)[self mineKeepArgument:index]; }
    @finally { [old release]; }
}
- (void)getArgument:(void *)argument atIndex:(NSInteger)index {
    NSData *data=[self mineArgument:index];if(!argument && data.length)mineRaise(NSInvalidArgumentException,@"Missing invocation argument destination");
    memcpy(argument,data.bytes,data.length);
}
- (NSMethodSignature *)methodSignature { return _methodSignature; }
- (id)target { id value=nil;[self getArgument:&value atIndex:0];return value; }
- (void)setTarget:(id)value { [self setArgument:&value atIndex:0]; }
- (SEL)selector { SEL value=NULL;[self getArgument:&value atIndex:1];return value; }
- (void)setSelector:(SEL)value { [self setArgument:&value atIndex:1]; }
- (BOOL)argumentsRetained { return _argumentsRetained; }
- (void)retainArguments {
    if(_argumentsRetained)return;
    _keepers=[NSMutableDictionary new];
    for(NSUInteger i=0;i<_arguments.count;++i)[self mineKeepArgument:i];
    _argumentsRetained=YES;
}
- (void)setReturnValue:(void *)value {
    if(!value && _result.length)mineRaise(NSInvalidArgumentException,@"Missing invocation return bytes");
    memcpy(_result.mutableBytes,value,_result.length);
}
- (void)getReturnValue:(void *)value {
    if(!value && _result.length)mineRaise(NSInvalidArgumentException,@"Missing invocation return destination");
    memcpy(value,_result.bytes,_result.length);
}
- (void)invokeWithTarget:(id)target { self.target=target;[self invoke]; }
- (void)invoke {
    [self mineInvokeImplementation:NULL];
}
- (void)mineInvokeImplementation:(IMP)implementation {
    if (!self.selector) mineRaise(NSInvalidArgumentException, @"Invocation has no selector");
    MineABIShape returned = mineABIClassify(_methodSignature.methodReturnType);
    struct MineInvocationFrame frame = {0};
    MineABICursor cursor = {0};
    void *entry = implementation ? (void *)implementation : (void *)objc_msgSend;
#if defined(__arm64__)
    if (returned.memory) frame.indirectResult = (uintptr_t)_result.mutableBytes;
    NSMutableArray *indirectCopies = nil;
#else
    if (returned.x87) mineRaise(NSInvalidArgumentException, @"Invocation x87 returns are not implemented");
    if (returned.memory) {
        frame.integers[cursor.integers++] = (uintptr_t)_result.mutableBytes;
        if (!implementation) entry = (void *)objc_msgSend_stret;
    }
#endif
    NSMutableData *stack = nil;
    for (NSUInteger i = 0; i < _arguments.count; ++i) {
        const char *type = unqualified([_methodSignature getArgumentTypeAtIndex:i]);
        NSData *argument = _arguments[i];
        const void *bytes = argument.bytes;
        MineABIShape shape = mineABIClassify(type);
        BOOL integerScalar = mineABIIntegerScalar(*type);
#if defined(__arm64__)
        // The target may use the caller's by-value temporary as writable
        // storage. Keep it independent of the invocation's saved argument.
        const void *indirect = NULL;
        if (shape.memory) {
            if (!indirectCopies) indirectCopies = [NSMutableArray array];
            NSMutableData *copy = [NSMutableData dataWithData:argument];
            [indirectCopies addObject:copy];
            indirect = copy.mutableBytes;
            bytes = &indirect;
            shape = mineABIArgument(shape);
        }
#endif
        if (mineABIInRegisters(shape, &cursor)) {
            if (integerScalar)
                frame.integers[cursor.integers++] = mineABIExtendInteger(*type, bytes, shape.size);
            else
                mineABIPackWords(shape, bytes, frame.integers, frame.vectors, &cursor);
        } else if (shape.size) {
            NSUInteger offset = mineABIStackOffset(shape, &cursor);
            if (!stack) stack = [NSMutableData data];
            [stack setLength:cursor.stackBytes];
#if !defined(__arm64__)
            if (integerScalar) {
                uint64_t extended = mineABIExtendInteger(*type, bytes, shape.size);
                memcpy((char *)stack.mutableBytes + offset, &extended, sizeof(extended));
                continue;
            }
#endif
            memcpy((char *)stack.mutableBytes + offset, bytes, shape.size);
        }
    }
    frame.stack = stack.bytes;
    frame.stackBytes = cursor.stackBytes;
    if (_result.length) memset(_result.mutableBytes, 0, _result.length);
    if (self.target) mineInvocationCall(entry, &frame);
    if (_result.length && !returned.memory) {
        MineABICursor output = {0};
        mineABIUnpackWords(returned, _result.mutableBytes, frame.integerResult, frame.vectorResult, &output);
    }
}
- (void)dealloc { [_methodSignature release];[_arguments release];[_result release];[_keepers release];[super dealloc]; }
@end
