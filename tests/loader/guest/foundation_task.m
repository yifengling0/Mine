/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <signal.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static NSString *readAll(NSPipe *p) {
    return [[NSString alloc] initWithData:p.fileHandleForReading.readDataToEndOfFile
                                 encoding:NSUTF8StringEncoding];
}
int main(int argc, char **argv) {
    @try {
        @autoreleasepool {
            NSProcessInfo *info = NSProcessInfo.processInfo;
            if (argc > 1 && !strcmp(argv[1], "child")) {
                CHECK(info.arguments.count == 3 && [info.arguments[2] isEqual:@"space $ literal"] &&
                      [info.environment[@"MINE_TASK_VALUE"] isEqual:@"verified"]);
                CHECK(!info.environment[@"MINE_TASK_PARENT"] && info.processIdentifier == getpid());
                fprintf(stdout, "%d|%s", getpid(),
                        NSFileManager.defaultManager.currentDirectoryPath.UTF8String);
                fprintf(stderr, "child stderr");
                return 27;
            }
            if (argc > 1 && !strcmp(argv[1], "hold")) {
                fputs("ready\n", stdout);
                fflush(stdout);
                sleep(10);
                return 7;
            }
            CHECK(info.processorCount >= info.activeProcessorCount &&
                  info.activeProcessorCount > 0 && info.physicalMemory > 0);
            double earliestUptime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
            double systemUptime = info.systemUptime;
            CHECK(earliestUptime > 0 && earliestUptime <= systemUptime &&
                  systemUptime <= clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9);
            NSOperatingSystemVersion v = {10, 13, 0}, future = {22, 0, 0};
            CHECK([info isOperatingSystemAtLeastVersion:v] &&
                  ![info isOperatingSystemAtLeastVersion:future]);
            CHECK(![info.globallyUniqueString isEqual:info.globallyUniqueString]);
            id<NSObject> activity = [info beginActivityWithOptions:NSActivityBackground reason:@"Task test"];
            CHECK(activity);
            [info endActivity:activity];
            [info endActivity:activity];
            __block BOOL activityExecuted = NO;
            [info performActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                reason:@"Task setup" usingBlock:^{ activityExecuted = YES; }];
            CHECK(activityExecuted);
            CHECK(!setenv("MINE_TASK_PARENT", "private", 1));
            char tmp[] = "/tmp/mine-task-XXXXXX";
            CHECK(mkdtemp(tmp));
            NSString *cwd = [NSString stringWithUTF8String:tmp];
            NSTask *t = [NSTask new];
            CHECK(t.qualityOfService == NSQualityOfServiceDefault && ![t suspend] && ![t resume]);
            t.qualityOfService = NSQualityOfServiceUtility;
            CHECK(t.qualityOfService == NSQualityOfServiceUtility);
            t.executableURL = NSBundle.mainBundle.executableURL;
            t.currentDirectoryPath = cwd;
            t.arguments = @[ @"child", @"space $ literal" ];
            t.environment = @{@"MINE_TASK_VALUE" : @"verified"};
            NSPipe *stdoutPipe = [NSPipe pipe], *stderrPipe = [NSPipe pipe];
            t.standardOutput = stdoutPipe;
            t.standardError = stderrPipe;
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block BOOL callback = NO;
            t.terminationHandler = ^(NSTask *finished) {
              callback = !finished.running && finished.terminationStatus == 27;
              dispatch_semaphore_signal(done);
            };
            NSError *error = nil;
            CHECK([t launchAndReturnError:&error] && t.processIdentifier > 0);
            NSString *out = readAll(stdoutPipe), *err = readAll(stderrPipe);
            [t waitUntilExit];
            CHECK(([out isEqual:[NSString stringWithFormat:@"%d|%@", t.processIdentifier, cwd]] &&
                   [err isEqual:@"child stderr"]));
            CHECK(t.terminationReason == NSTaskTerminationReasonExit && t.terminationStatus == 27 &&
                  dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2000000000)) ==
                      0 &&
                  callback);
            @try {
                t.arguments = @[];
                CHECK(0);
            } @catch (NSException *e) {
                CHECK([e.name isEqual:NSInvalidArgumentException]);
            }
            @try {
                t.qualityOfService = NSQualityOfServiceBackground;
                CHECK(0);
            } @catch (NSException *e) {
                CHECK([e.name isEqual:NSInvalidArgumentException]);
            }
            NSTask *bad = [NSTask new];
            bad.launchPath = [cwd stringByAppendingPathComponent:@"absent"];
            CHECK(![bad launchAndReturnError:&error] && error && !bad.running);
            NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
            bad.launchPath = @"/usr/bin/cat";
            bad.standardInput = input;
            bad.standardOutput = output;
            CHECK([bad launchAndReturnError:NULL]);
            [input.fileHandleForWriting
                writeData:[@"stream" dataUsingEncoding:NSUTF8StringEncoding]];
            [input.fileHandleForWriting closeFile];
            CHECK([readAll(output) isEqual:@"stream"]);
            [bad waitUntilExit];
            CHECK(bad.terminationStatus == 0);
            NSTask *signal = [NSTask new];
            signal.executableURL = NSBundle.mainBundle.executableURL;
            signal.arguments = @[ @"hold" ];
            NSPipe *ready = [NSPipe pipe];
            signal.standardOutput = ready;
            signal.standardError = NSFileHandle.fileHandleWithNullDevice;
            [signal launch];
            CHECK([[[NSString alloc] initWithData:[ready.fileHandleForReading readDataOfLength:6]
                                         encoding:NSASCIIStringEncoding] isEqual:@"ready\n"]);
            CHECK([signal suspend] && [signal resume]);
            [signal terminate];
            [signal waitUntilExit];
            CHECK(![signal suspend] && ![signal resume]);
            CHECK(signal.terminationReason == NSTaskTerminationReasonUncaughtSignal &&
                  signal.terminationStatus == SIGTERM);
            CHECK([NSFileManager.defaultManager removeItemAtPath:cwd error:NULL]);
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("foundation-task:Mach-O child PID signals exit pipes native helper cwd environment");
    return 0;
}
