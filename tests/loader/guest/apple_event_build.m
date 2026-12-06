/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <CoreServices/AEHelpers.h>
#include <CoreServices/Files.h>
#include <stdio.h>

#define CHECK(condition) do { \
    if (!(condition)) { fprintf(stderr, "Apple event build line %d\n", __LINE__); return 1; } \
} while (0)

static int checkBuild(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc >= 1);
        FSRef file;
        CHECK(!FSPathMakeRef((const UInt8 *)argv[0], &file, NULL));
        AEDesc alias;
        CHECK(!AECoercePtr('fsrf', &file, sizeof(file), 'alis', &alias));
        const OSType target = 'MACS';
        NSAppleEventDescriptor *comment = [NSAppleEventDescriptor descriptorWithString:@"Archive comment"];
        AEDesc result;
        AEBuildError error;
        CHECK(!AEBuildAppleEvent('core', 'setd', 'sign', &target, sizeof(target), -1, 0, &result, &error,
              "'----':'obj '{form:enum(prop),seld:type(comt),want:type(prop),"
              "from:'obj '{form:enum(indx),want:type(file),seld:@,from:null()}},data:@,~skip:@",
              &alias, comment.aeDesc, (const AEDesc *)NULL));
        NSAppleEventDescriptor *event = (id)result.dataHandle;
        NSAppleEventDescriptor *direct = [event paramDescriptorForKeyword:'----'];
        NSAppleEventDescriptor *subject = [direct descriptorForKeyword:'from'];
        CHECK(event.eventClass == 'core' && event.eventID == 'setd' && direct.descriptorType == 'obj ');
        CHECK([[subject descriptorForKeyword:'seld'] fileURLValue].isFileURL);
        CHECK([[[event paramDescriptorForKeyword:'data'] stringValue] isEqualToString:@"Archive comment"]);
        CHECK(![event paramDescriptorForKeyword:'skip']);
        CHECK(AEBuildParameters(&result, &error, "data:long(9),oops") == -1740 && error.fError);
        CHECK([[[event paramDescriptorForKeyword:'data'] stringValue] isEqualToString:@"Archive comment"]);
        AEDisposeDesc(&alias);
        AEDisposeDesc(&result);
        CHECK(!AEBuildDesc(&result, &error, "[long(@), 'raw '($a0 ff$), {form:enum(prop)}]", 57));
        NSAppleEventDescriptor *list = (id)result.dataHandle;
        CHECK(list.numberOfItems == 3 && [list descriptorAtIndex:1].int32Value == 57);
        CHECK([list descriptorAtIndex:2].data.length == 2 && [list descriptorAtIndex:3].isRecordDescriptor);
        AEDisposeDesc(&result);
        CHECK(AEBuildDesc(&result, &error, "{oops long(1)}") == -1740 && error.fError == aeBuildSyntaxNoColon);
        puts("apple-event-build: typed records, FSRef alias, substitutions and syntax rollback");
    }
    return 0;
}

int main(int argc, char **argv) {
    @try { return checkBuild(argc, argv); }
    @catch (NSException *exception) {
        fprintf(stderr, "%s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
        return 1;
    }
}
