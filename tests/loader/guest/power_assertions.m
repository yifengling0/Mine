/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <string.h>
#include <unistd.h>
int main(int argc,char **argv) {
    @autoreleasepool {
        CHECK(IOPMCopyAssertionsByProcess(NULL) == kIOReturnBadArgument);
        CFDictionaryRef byProcess = NULL;
        CHECK(IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess && [(NSDictionary *)byProcess count] == 0);
        CFRelease(byProcess);
        IOPMAssertionID assertion=42;
        CHECK(IOPMAssertionCreateWithName(NULL,255,(CFStringRef)@"test",&assertion)==kIOReturnBadArgument && assertion==0);
        CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoIdleSleep,1,(CFStringRef)@"test",&assertion)==kIOReturnBadArgument && assertion==0);
        CHECK(IOPMAssertionCreateWithName((CFStringRef)@"Unknown",255,(CFStringRef)@"test",&assertion)==kIOReturnUnsupported && assertion==0);
        NSMutableString *name = [NSMutableString stringWithString:@"Inactive"];
        CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep,0,(CFStringRef)name,&assertion)==0 && assertion);
        [name appendString:@" modified"];
        NSDictionary *properties = (NSDictionary *)IOPMAssertionCopyProperties(assertion);
        CHECK([properties[(id)kIOPMAssertionNameKey] isEqual:@"Inactive"]);
        CHECK([properties[(id)kIOPMAssertionTypeKey] isEqual:(id)kIOPMAssertionTypeNoDisplaySleep]);
        CHECK([properties[(id)kIOPMAssertionLevelKey] isEqual:@(kIOPMAssertionLevelOff)]);
        [properties release];
        CHECK(IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess && [(NSDictionary *)byProcess count] == 0);
        CFRelease(byProcess);
        CHECK(IOPMAssertionRelease(assertion)==0 && IOPMAssertionRelease(assertion)==kIOReturnBadArgument);
        CHECK(IOPMAssertionCopyProperties(assertion) == NULL);
        assertion=0;CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Remote",kIOPMUserActiveRemote,&assertion)==kIOReturnUnsupported && !assertion);
        if(argc>1 && !strcmp(argv[1],"unavailable")) {
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoDisplaySleep,255,(CFStringRef)@"Absent",&assertion)==kIOReturnUnsupported && !assertion);
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypeNoIdleSleep,255,(CFStringRef)@"Absent",&assertion)==kIOReturnUnsupported && !assertion);
            CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Absent",kIOPMUserActiveLocal,&assertion)==kIOReturnUnsupported && !assertion);
            puts("power:unavailable services return errors");return 0;
        }
        if(argc>1 && !strcmp(argv[1],"fixture")) {
            IOPMAssertionID display=0,idle=0,sleep=0,activity=0;
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep,255,(CFStringRef)@"Mine probe display",&display)==0 && display);
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,255,(CFStringRef)@"Mine probe idle",&idle)==0 && idle && idle!=display);
            CHECK(IOPMAssertionCreateWithName(kIOPMAssertionTypePreventSystemSleep,255,(CFStringRef)@"Mine probe sleep",&sleep)==0 && sleep && sleep!=idle);
            CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Mine probe activity",kIOPMUserActiveLocal,&activity)==0 && activity);
            IOPMAssertionID previous=activity;
            CHECK(IOPMAssertionDeclareUserActivity((CFStringRef)@"Mine probe activity",kIOPMUserActiveLocal,&activity)==0 && activity==previous);
            CHECK(IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess);
            NSArray *active = [(NSDictionary *)byProcess objectForKey:@(getpid())];
            CHECK(active.count == 3);
            properties = (NSDictionary *)IOPMAssertionCopyProperties(display);
            CHECK([active containsObject:properties]);
            CHECK([properties[(id)kIOPMAssertionLevelKey] isEqual:@(kIOPMAssertionLevelOn)]);
            [properties release];
            puts("power:held");fflush(stdout);char input;
            CHECK(read(0,&input,1)==1);
            CHECK(IOPMAssertionRelease(display)==0 && IOPMAssertionRelease(idle)==0 && IOPMAssertionRelease(sleep)==0 && IOPMAssertionRelease(activity)==0);
            CHECK(active.count == 3);
            CFRelease(byProcess);
            CHECK(IOPMCopyAssertionsByProcess(&byProcess) == kIOReturnSuccess && [(NSDictionary *)byProcess count] == 0);
            CFRelease(byProcess);
            puts("power:released");fflush(stdout);CHECK(read(0,&input,1)==1);
        }
    }
    puts("power:validation inactive assertions and ownership");return 0;
}
