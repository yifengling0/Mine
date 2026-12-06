/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScript.h>

int main(void) {
    @autoreleasepool {
        JSVirtualMachine *machine = [JSVirtualMachine new];
        JSContext *first = [[JSContext alloc] initWithVirtualMachine:machine];
        JSContext *second = [[JSContext alloc] initWithVirtualMachine:machine];
        CHECK(machine && first && second);
        CHECK(first.virtualMachine == machine && second.virtualMachine == machine);
        CHECK([JSContext contextWithJSGlobalContextRef:first.JSGlobalContextRef].virtualMachine == machine);

        JSValue *object = [first evaluateScript:@"globalThis.privateValue = 1; ({ count: 42 })"];
        CHECK(object.isObject);
        CHECK([[second evaluateScript:@"typeof privateValue"].toString isEqual:@"undefined"]);
        [second setObject:object forKeyedSubscript:@"shared"];
        CHECK([second evaluateScript:@"shared.count += 1"].toDouble == 43);
        CHECK([object objectForKeyedSubscript:@"count"].toDouble == 43);

        JSContext *isolated = [[JSContext alloc] init];
        CHECK(isolated.virtualMachine && isolated.virtualMachine != machine);
        CHECK(![JSValue valueWithObject:object inContext:isolated]);
        [isolated release];
        [first release];
        [second release];
        [machine release];
    }
    puts("JavaScriptCore virtual machine and shared values passed");
    return 0;
}
