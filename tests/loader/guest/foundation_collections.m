/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdio.h>
#define TEST(x)                                                                                    \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "collection line %d: %s\n", __LINE__, #x);                             \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
@interface MineCollectionCollisionKey : NSObject <NSCopying> {
    NSUInteger _value;
}
- (instancetype)initWithValue:(NSUInteger)value;
@end
@implementation MineCollectionCollisionKey
- (instancetype)initWithValue:(NSUInteger)value {if((self=[super init]))_value=value;return self;}
- (id)copyWithZone:(NSZone *)zone {return self;}
- (NSUInteger)hash {return 7;}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:MineCollectionCollisionKey.class] &&
        _value==((MineCollectionCollisionKey *)other)->_value;
}
@end
static MineCollectionCollisionKey *collisionKey(NSUInteger value) {
    return [[MineCollectionCollisionKey alloc]initWithValue:value];
}
static int dictionaryCollisions(void) {
    NSMutableDictionary *values=[NSMutableDictionary dictionary];
    for(NSUInteger count=1;count<=10;count++) {
        values[collisionKey(count)]=@(count);
        for(NSUInteger i=1;i<=count;i++)
            TEST([values[collisionKey(i)]unsignedIntegerValue]==i);
        TEST(!values[collisionKey(100)]);
    }
    values[collisionKey(3)]=@33;
    TEST(values.count==10 && [values[collisionKey(3)]intValue]==33);
    [values removeObjectForKey:collisionKey(3)];
    TEST(values.count==9 && !values[collisionKey(3)] && [values[collisionKey(10)]intValue]==10);
    return 0;
}
static __weak NSMutableDictionary *workerBag;
static __weak id workerValue;
static void *worker(void *unused) {
    @autoreleasepool {
        NSMutableDictionary *bag = NSThread.currentThread.threadDictionary;
        if (bag.count || bag == NSThread.mainThread.threadDictionary ||
            bag != NSThread.currentThread.threadDictionary)
            return (void *)1;
        workerBag = bag;
        @autoreleasepool {
            id val = [NSObject new];
            workerValue = val;
            bag[@"key"] = val;
        }
        if (!workerValue || workerValue != bag[@"key"])
            return (void *)2;
    }
    return NULL;
}
int main(void) {
    @autoreleasepool {
        TEST(!dictionaryCollisions());
        NSArray<NSString *> *fixed = @[ @"first", @"last" ];
        NSMutableString *mutable=[NSMutableString stringWithString:@"original"];
        NSArray *source=@[mutable];
        NSArray *copiedItems=[[NSArray alloc] initWithArray:source copyItems:YES];
        NSArray *retainedItems=[[NSArray alloc] initWithArray:source copyItems:NO];
        [mutable appendString:@" changed"];
        TEST([copiedItems[0] isEqual:@"original"] && retainedItems[0]==mutable && copiedItems[0]!=mutable);
        TEST(([[[NSArray alloc] initWithObjects:@"first",@"last",nil] isEqual:fixed]));
        NSMutableArray *fromArguments=[[NSMutableArray alloc] initWithObjects:@1,@2,nil];[fromArguments addObject:@3];
        TEST(([fromArguments isEqual:@[@1,@2,@3]]));
        NSMutableArray *removal=[@[@1,@2,@1,@3,@2] mutableCopy];
        [removal removeObjectsInArray:@[@1,@8]];
        TEST(([removal isEqual:@[@2,@3,@2]]));
        [removal removeObjectsInArray:@[]];TEST(removal.count==3);
        [removal removeObjectsInArray:removal];TEST(removal.count==0);
        id equalOne=collisionKey(1),equalTwo=collisionKey(1),different=collisionKey(2);
        removal=[@[equalOne,different,equalOne] mutableCopy];
        [removal removeObjectsInArray:@[equalTwo]];
        TEST(removal.count==1 && removal[0]==different);
        TEST(([[NSDictionary dictionaryWithObjectsAndKeys:@1,@"a",@2,@"b",@3,@"a",nil] isEqual:@{@"a":@3,@"b":@2}]));
        TEST([NSDictionary dictionaryWithObjectsAndKeys:nil].count==0);
        NSMutableDictionary *variadic=[[NSMutableDictionary alloc] initWithObjectsAndKeys:fixed,@"items",nil];
        variadic[@"extra"]=@YES;TEST(variadic.count==2 && variadic[@"items"]==fixed);
        BOOL badPair=NO;
        @try{(void)[NSDictionary dictionaryWithObjectsAndKeys:@1,nil];}@catch(NSException *e){badPair=[e.name isEqual:NSInvalidArgumentException];}
        TEST(badPair);
        NSMutableArray *work = [fixed mutableCopy];
        [work insertObject:@"middle" atIndex:1];
        work[3] = @"tail";
        [work removeObjectAtIndex:0];
        NSArray *saved = [work copy];
        work[0] = @"change";
        TEST(([saved isEqual:@[ @"middle", @"last", @"tail" ]] &&
              [fixed.lastObject isEqual:@"last"]));
        TEST([work subarrayWithRange:NSMakeRange(1, 2)].count == 2 &&
             [fixed indexOfObject:@"missing"] == NSNotFound);
        BOOL caught = NO;
        @try {
            (void)work[4];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSRangeException];
        }
        TEST(caught);
        caught = NO;
        @try {
            for (id o in work)
                [work addObject:o];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSGenericException];
        }
        TEST(caught);
        NSMutableString *key = [NSMutableString stringWithString:@"k"];
        NSMutableDictionary *d = [@{@"orig" : fixed} mutableCopy];
        __weak id weak;
        @autoreleasepool {
            id v = [NSObject new];
            weak = v;
            d[key] = v;
            [key appendString:@"!"];
            TEST(d[@"k"] == v && d[key] == nil);
        }
        TEST(weak != nil && d.count == 2);
        @autoreleasepool {
            NSArray *keys = d.allKeys;
            TEST([keys containsObject:@"orig"] && [keys containsObject:@"k"]);
        }
        d[@"k"] = nil;
        TEST(weak == nil);
        TEST(([d isEqualToDictionary:@{@"orig" : fixed}]));
        NSDictionary *parallel = [[NSDictionary alloc] initWithObjects:@[@1, @2]
                                                               forKeys:@[@"a", @"b"]];
        TEST(([parallel isEqualToDictionary:@{@"a" : @1, @"b" : @2}]));
        NSMutableDictionary *editable = [[NSMutableDictionary alloc] initWithObjects:@[@1]
                                                                               forKeys:@[@"a"]];
        editable[@"a"] = @3;
        TEST([editable[@"a"] isEqual:@3]);
        NSException *e = [NSException exceptionWithName:NSGenericException
                                                 reason:@"test"
                                               userInfo:d];
        [d removeAllObjects];
        TEST(e.userInfo.count == 1 && e.userInfo[@"orig"] == fixed);
        NSMutableDictionary *bag = NSThread.currentThread.threadDictionary;
        bag[@"key"] = @"main";
        pthread_t t;
        void *result = (void *)3;
        TEST(!pthread_create(&t, NULL, worker, NULL));
        TEST(!pthread_join(t, &result) && !result);
        TEST(!workerBag && !workerValue && [bag[@"key"] isEqual:@"main"] &&
             bag == NSThread.mainThread.threadDictionary);
    }
    puts("foundation-collections:literals key-copy enumeration mutation snapshots "
         "thread-dictionary");
    return 0;
}
