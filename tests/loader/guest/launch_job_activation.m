/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <ServiceManagement/ServiceManagement.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CHECK(c) do { if (!(c)) { fprintf(stderr, "line %d: %s\n", __LINE__, #c); return 1; } } while (0)

@protocol LaunchJobEcho
- (void)echo:(NSString *)message reply:(void (^)(NSString *))reply;
@end

@interface LaunchJobServer : NSObject <NSXPCListenerDelegate, LaunchJobEcho> {
    NSMutableArray *_connections;
}
@end

@implementation LaunchJobServer
- (instancetype)init {
    if ((self = [super init])) _connections = [NSMutableArray new];
    return self;
}
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection {
    (void)listener;
    if (connection.processIdentifier <= 0 || connection.effectiveUserIdentifier != geteuid()) return NO;
    connection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(LaunchJobEcho)];
    connection.exportedObject = self;
    [_connections addObject:connection];
    [connection resume];
    return YES;
}
- (void)echo:(NSString *)message reply:(void (^)(NSString *))reply {
    const char *value = getenv("MINE_PROBE_JOB_VALUE");
    reply([NSString stringWithFormat:@"%@:%s", message, value ?: "missing"]);
}
- (void)dealloc { [_connections release]; [super dealloc]; }
@end

static int waitFailure(NSString *name, NSXPCConnectionOptions options) {
    NSXPCConnection *connection = [[[NSXPCConnection alloc] initWithMachServiceName:name options:options] autorelease];
    CHECK(connection);
    __block int invalidated = 0;
    connection.invalidationHandler = ^{ __atomic_store_n(&invalidated, 1, __ATOMIC_RELEASE); };
    [connection resume];
    for (int attempt = 0; attempt < 500; attempt++) {
        if (__atomic_load_n(&invalidated, __ATOMIC_ACQUIRE)) return 0;
        usleep(10000);
    }
    [connection invalidate];
    return 1;
}

static int ledgerAppend(const char *path) {
    int fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0600);
    CHECK(fd >= 0);
    char line[32];
    int length = snprintf(line, sizeof(line), "%d\n", getpid());
    CHECK(write(fd, line, length) == length);
    close(fd);
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        CHECK(argc >= 3);
        const char *mode = argv[1];
        NSString *name = [NSString stringWithUTF8String:argv[2]];
        if (!strcmp(mode, "serve") || !strcmp(mode, "plain")) {
            CHECK(argc == 5);
            char directory[PATH_MAX];
            CHECK(getcwd(directory, sizeof(directory)) && !strcmp(directory, argv[4]));
            if (!strcmp(mode, "plain")) {
                CHECK(ledgerAppend(argv[3]) == 0);
                for (;;) sleep(60);
            }
            NSXPCListener *listener = [[NSXPCListener alloc] initWithMachServiceName:name];
            CHECK(listener);
            LaunchJobServer *server = [LaunchJobServer new];
            listener.delegate = server;
            CHECK(ledgerAppend(argv[3]) == 0);
            [listener resume];
            for (;;) sleep(60);
        }
        if (!strcmp(mode, "absent")) return waitFailure(name, 0);
        if (!strcmp(mode, "privileged")) return waitFailure(name, NSXPCConnectionPrivileged);
        if (!strcmp(mode, "reserved")) {
            NSXPCListener *listener = [[NSXPCListener alloc] initWithMachServiceName:name];
            [listener release];
            CHECK(!listener);
            return 0;
        }
        if (!strcmp(mode, "client")) {
            NSXPCConnection *connection = [[[NSXPCConnection alloc]
                initWithMachServiceName:name options:0] autorelease];
            connection.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(LaunchJobEcho)];
            [connection resume];
            __block NSString *answer = nil;
            id<LaunchJobEcho> relay = [connection synchronousRemoteObjectProxyWithErrorHandler:^(NSError *error) {
                fprintf(stderr, "service call failed: %ld\n", (long)error.code);
            }];
            [relay echo:@"hello" reply:^(NSString *value) { answer = [value copy]; }];
            CHECK([answer isEqual:@"hello:registration"] && connection.effectiveUserIdentifier == geteuid());
            printf("PID %d\n", connection.processIdentifier);
            [answer release];
            [connection invalidate];
            return 0;
        }

        CHECK(argc >= 4);
        NSString *label = [NSString stringWithUTF8String:argv[3]];
        if (!strcmp(mode, "catalog")) {
            CHECK(argc == 5);
            int expected = atoi(argv[4]);
            CHECK(!SMJobCopyDictionary(kSMDomainSystemLaunchd, (CFStringRef)label) &&
                  !SMCopyAllJobDictionaries(kSMDomainSystemLaunchd) &&
                  !SMJobCopyDictionary(kSMDomainUserLaunchd, CFSTR("../wrong")));
            NSDictionary *job = (NSDictionary *)SMJobCopyDictionary(kSMDomainUserLaunchd, (CFStringRef)label);
            NSArray *jobs = (NSArray *)SMCopyAllJobDictionaries(kSMDomainUserLaunchd);
            CHECK(jobs && jobs.count == (expected < 0 ? 0u : 1u));
            if (expected < 0) CHECK(!job);
            else {
                CHECK([job[@"Label"] isEqual:label] && [jobs.firstObject isEqual:job]);
                CHECK([job[@"EnvironmentVariables"][@"MINE_PROBE_JOB_VALUE"] isEqual:@"registration"]);
                CHECK(job[@"environment"] == nil && job[@"start"] == nil);
                if (expected) CHECK([job[@"PID"] intValue] == expected);
                else CHECK(!job[@"PID"] && [job[@"MachServices"][name] isEqual:@YES]);
            }
            [jobs release];
            [job release];
            return 0;
        }
        CFErrorRef problem = NULL;
        if (!strcmp(mode, "remove")) {
            CHECK(SMJobRemove(kSMDomainUserLaunchd, (CFStringRef)label, NULL, true, &problem) && !problem);
            return 0;
        }
        CHECK(argc == 7);
        NSString *program = [NSString stringWithUTF8String:argv[4]];
        NSString *ledger = [NSString stringWithUTF8String:argv[5]];
        NSString *working = [NSString stringWithUTF8String:argv[6]];
        BOOL eager = !strcmp(mode, "eager");
        NSMutableDictionary *job = [@{
            @"Label": label, @"ProgramArguments": @[program, eager ? @"plain" : @"serve", name, ledger, working],
            @"EnvironmentVariables": @{@"MINE_PROBE_JOB_VALUE": @"registration"}, @"WorkingDirectory": working,
        } mutableCopy];
        if (eager) job[@"RunAtLoad"] = @YES;
        else job[@"MachServices"] = @{name: @YES};
        CFStringRef domain = !strcmp(mode, "system") ? kSMDomainSystemLaunchd : kSMDomainUserLaunchd;
        Boolean submitted = SMJobSubmit(domain, (CFDictionaryRef)job, NULL, &problem);
        [job release];
        if (!strcmp(mode, "submit") || eager) {
            if (problem) fprintf(stderr, "job error %ld\n", (long)CFErrorGetCode(problem));
            CHECK(submitted && !problem);
        } else {
            if (submitted || !problem)
                fprintf(stderr, "expected rejection for %s, submitted=%d reported-error=%d\n", mode, submitted, problem != NULL);
            CHECK(!submitted && problem);
            int expected = !strcmp(mode, "duplicate") ? EEXIST : !strcmp(mode, "system") ? EACCES : ENOTSUP;
            CHECK(CFErrorGetCode(problem) == expected);
            CFRelease(problem);
        }
        return 0;
    }
}
