/* SPDX-License-Identifier: MIT -- own bundled Application-service discovery and launch, using existing NSTask/ExecSpawn. */
#import "NSXPCInternal.h"
#import <mine/extension_metadata.h>
#import <Foundation/NSBundle.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSTask.h>
#import <Foundation/NSThread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
@interface NSTask (MineApplicationServiceLaunch)
- (BOOL)mineLaunchApplicationServiceAndReturnError:(NSError **)error;
@end
static NSString*child(NSString*a,NSString*b){return[a stringByAppendingPathComponent:b];}
static void addContainer(NSMutableArray*containers,NSMutableSet*seen,NSBundle*b){if(!b)return;NSString*path=b.bundlePath;if([seen containsObject:path])return;[seen addObject:path];[containers addObject:b];}
NSBundle *mineXPCResolveService(NSString*identifier,NSError**error){
 NSMutableArray*containers=[NSMutableArray array];NSMutableSet*seen=[NSMutableSet set];addContainer(containers,seen,NSBundle.mainBundle);for(NSBundle*b in NSBundle.allFrameworks)addContainer(containers,seen,b);for(NSBundle*b in NSBundle.allBundles)addContainer(containers,seen,b);
 NSFileManager*fs=NSFileManager.defaultManager;NSBundle*match=nil;
 for(NSUInteger index=0;index<containers.count;index++){
  NSBundle*container=containers[index];NSString*path=container.bundlePath;
  // Only standard bundle containers are traversed. Identifier lookup never turns into a path or an executable-name policy.
  for(NSString*frameworkRoot in @[container.privateFrameworksPath,child(path,@"Frameworks")])for(NSString*name in[fs contentsOfDirectoryAtPath:frameworkRoot error:NULL])if([name.pathExtension.lowercaseString isEqual:@"framework"])addContainer(containers,seen,[NSBundle bundleWithPath:child(frameworkRoot,name)]);
  for(NSString*serviceRoot in @[child(path,@"Contents/XPCServices"),child(path,@"XPCServices")])for(NSString*name in[fs contentsOfDirectoryAtPath:serviceRoot error:NULL]){
   if(![name.pathExtension.lowercaseString isEqual:@"xpc"])continue;NSBundle*b=[NSBundle bundleWithPath:child(serviceRoot,name)];if(![b.bundleIdentifier isEqual:identifier])continue;
   if(match&&![match.bundlePath isEqual:b.bundlePath]){if(error)*error=mineXPCError(4099,@"The bundled XPC service identifier is ambiguous");return nil;}match=b;
  }
 }
 if(!match){if(error)*error=mineXPCError(4099,@"No matching bundled XPC service exists");return nil;}
 return mineXPCValidateServiceBundle(match,error)?match:nil;
}
BOOL mineXPCValidateServiceBundle(NSBundle*match,NSError**error){
 NSDictionary*info=mineExtensionInfo(match,error);if(!info)return NO;NSDictionary*service=info[@"XPCService"];NSString*type=[service isKindOfClass:NSDictionary.class]?service[@"ServiceType"]:nil,*loop=[service isKindOfClass:NSDictionary.class]?service[@"RunLoopType"]:nil;
 if(![info[@"CFBundlePackageType"]isEqual:@"XPC!"]||![type isEqual:@"Application"]){if(error)*error=mineXPCError(4099,@"This bundle is not an Application XPC service");return NO;}
 if(loop&&![loop isEqual:@"dispatch_main"]&&![loop isEqual:@"NSRunLoop"]){if(error)*error=mineXPCError(4099,@"The XPC service requires an unsupported application or extension host");return NO;}
 if(service[@"_AdditionalSubServices"]){if(error)*error=mineXPCError(4099,@"Additional XPC subservices need a real service host");return NO;}
 if(!match.executablePath){if(error)*error=mineXPCError(4099,@"The XPC service executable does not exist");return NO;}return YES;
}
NSXPCListenerEndpoint *mineXPCFreshServiceEndpoint(void){NSXPCListener*l=[[NSXPCListener anonymousListener]retain];NSXPCListenerEndpoint*endpoint=[[l.endpoint retain]autorelease];[l invalidate];[l release];return endpoint;}

static NSTask *launchService(NSBundle *bundle, const struct mine_xpc_endpoint *address,
                             BOOL cTransport, NSError **error) {
    NSMutableDictionary *environment =
        [NSMutableDictionary dictionaryWithDictionary:NSProcessInfo.processInfo.environment];
    environment[@"MINE_NSXPC_SERVICE_ENDPOINT"] =
        [[NSData dataWithBytes:address length:sizeof(*address)] base64EncodedStringWithOptions:0];
    environment[@"MINE_NSXPC_SERVICE_IDENTIFIER"] = bundle.bundleIdentifier;
    if (cTransport) environment[@"MINE_XPC_SERVICE_PARENT_PID"] = [@(getpid()) stringValue];
    else [environment removeObjectForKey:@"MINE_XPC_SERVICE_PARENT_PID"];
    NSTask *task = [[[NSTask alloc] init] autorelease];
    task.executableURL = bundle.executableURL;
    task.environment = environment;
    // Dedicated service attrs leave the sending libdispatch worker's mask intact.
    return [task mineLaunchApplicationServiceAndReturnError:error] ? task : nil;
}

NSTask *mineXPCLaunchService(NSBundle *bundle, NSXPCListenerEndpoint *endpoint, NSError **error) {
    struct mine_xpc_endpoint address;
    if (![endpoint mineGetAddress:&address]) {
        if (error) *error = mineXPCError(4099, @"Invalid XPC activation address");
        return nil;
    }
    return launchService(bundle, &address, NO, error);
}

NSTask *mineXPCLaunchCService(const char *name, const struct mine_xpc_endpoint *address) {
    NSBundle *bundle = mineXPCResolveService([NSString stringWithUTF8String:name], NULL);
    return bundle ? launchService(bundle, address, YES, NULL) : nil;
}

BOOL mineXPCGetCServiceContext(struct mine_xpc_endpoint *address, pid_t *parent, BOOL *useRunLoop) {
    const char *identifier = getenv("MINE_NSXPC_SERVICE_IDENTIFIER");
    const char *encoded = getenv("MINE_NSXPC_SERVICE_ENDPOINT");
    const char *launcher = getenv("MINE_XPC_SERVICE_PARENT_PID");
    if (!identifier || !encoded || !launcher) return NO;
    char *end;
    long pid = strtol(launcher, &end, 10);
    if (*end || pid <= 0 || (long)(pid_t)pid != pid) return NO;
    NSBundle *bundle = NSBundle.mainBundle;
    if (![bundle.bundleIdentifier isEqual:[NSString stringWithUTF8String:identifier]] ||
        !mineXPCValidateServiceBundle(bundle, NULL)) return NO;
    NSData *data = [[[NSData alloc] initWithBase64EncodedString:[NSString stringWithUTF8String:encoded]
                                                        options:0] autorelease];
    if (data.length != sizeof(*address)) return NO;
    memcpy(address, data.bytes, sizeof(*address));
    *parent = (pid_t)pid;
    *useRunLoop = [bundle.infoDictionary[@"XPCService"][@"RunLoopType"] isEqual:@"NSRunLoop"];
    return YES;
}

void mineXPCRunCServiceLoop(void) {
    [[NSRunLoop mainRunLoop] run];
}
void mineXPCRetireService(NSTask*task){
 if(!task)return;[task retain];[NSThread detachNewThreadWithBlock:^{@autoreleasepool{usleep(300000);if(task.running)[task terminate];[task waitUntilExit];[task release];}}];
}
