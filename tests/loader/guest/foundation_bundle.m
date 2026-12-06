/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <CoreFoundation/CFBundle.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        BOOL localizationOnly = argc == 2 && !strcmp(argv[1], "--localization-only");
        CHECK([NSFileTypeForHFSTypeCode('MooV') isEqual:@"'MooV'"]);
        CHECK([NSFileTypeForHFSTypeCode(0x80424320) isEqual:@"'ÄBC '"]);
        if (argc == 2 && !localizationOnly) {
            NSBundle *plugin = [NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[1]]];
            CHECK(plugin && !plugin.loaded && NSClassFromString(@"MinePlugin") == Nil);
            __block int notices = 0;
            id observation =
                [NSNotificationCenter.defaultCenter addObserverForName:NSBundleDidLoadNotification
                                                                object:plugin
                                                                 queue:nil
                                                            usingBlock:^(NSNotification *n) {
                                                              notices++;
                                                            }];
            NSError *error = nil;
            CHECK([plugin loadAndReturnError:&error] && !error && plugin.loaded && notices == 1);
            Class cls = plugin.principalClass;
            CHECK(cls && cls == NSClassFromString(@"MinePlugin") &&
                  [NSBundle bundleForClass:cls] == plugin);
            CHECK([plugin load] && notices == 1);
            [NSNotificationCenter.defaultCenter removeObserver:observation];
            puts("foundation-bundle:guest plugin load class ownership notification");
            return 0;
        }
        if (argc == 4) {
            CHECK(!setenv("XDG_DATA_HOME", argv[1], 1));
            NSUserDefaults *store = [[NSUserDefaults alloc] initWithSuiteName:@"writers"];
            NSString *prefix = [NSString stringWithUTF8String:argv[2]];
            int count = atoi(argv[3]);
            for (int i = 0; i < count; i++)
                [store setInteger:i forKey:[prefix stringByAppendingFormat:@"%d", i]];
            CHECK([store synchronize]);
            puts("foundation-bundle:persisted writer keys");
            return 0;
        }
        char tmp[] = "/tmp/mine-bundle-XXXXXX";
        CHECK(mkdtemp(tmp));
        CHECK(!setenv("XDG_DATA_HOME", tmp, 1) && !setenv("XDG_CACHE_HOME", tmp, 1));
        NSString *root = [NSString stringWithUTF8String:tmp];
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *path = [root stringByAppendingPathComponent:@"Read.bundle"],
                 *contents = [path stringByAppendingPathComponent:@"Contents"];
        NSString *resources = [contents stringByAppendingPathComponent:@"Resources"],
                 *locale = [resources stringByAppendingPathComponent:@"fr.lproj"];
        CHECK([fm createDirectoryAtPath:locale
            withIntermediateDirectories:YES
                             attributes:nil
                                  error:NULL]);
        NSDictionary *info =
            @{@"CFBundleIdentifier" : @"test.mine.bundle", @"CFBundleDevelopmentRegion" : @"fr"};
        CHECK([info writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"]
                     atomically:YES]);
        CHECK([@"/* table */ \"hello\" = \"Bonjour\";"
            writeToFile:[locale stringByAppendingPathComponent:@"Localizable.strings"]
             atomically:YES
               encoding:NSUTF16StringEncoding
                  error:NULL]);
        NSString *german = [resources stringByAppendingPathComponent:@"de.lproj"];
        CHECK([fm createDirectoryAtPath:german withIntermediateDirectories:YES attributes:nil error:NULL]);
        CHECK([@"\"hello\" = \"Hallo\";" writeToFile:[german stringByAppendingPathComponent:@"Localizable.strings"]
            atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
        NSDictionary *plural = @{@"files" : @{
            @"NSStringLocalizedFormatKey" : @"%#@count@",
            @"count" : @{@"NSStringFormatSpecTypeKey" : @"NSStringPluralRuleType",
                         @"NSStringFormatValueTypeKey" : @"d", @"one" : @"%d Datei", @"other" : @"%d Dateien"}
        }};
        CHECK([plural writeToFile:[german stringByAppendingPathComponent:@"Localizable.stringsdict"] atomically:YES]);
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        CHECK(bundle && [bundle.infoDictionary isEqual:info] &&
              bundle == [NSBundle bundleWithURL:bundle.bundleURL]);
        CHECK([[bundle localizedStringForKey:@"hello" value:nil table:nil] isEqual:@"Bonjour"] &&
              [[bundle localizedStringForKey:@"other" value:@"fallback"
                                       table:nil] isEqual:@"fallback"]);
        CHECK(([[bundle localizedStringForKey:@"hello" value:nil table:nil localizations:@[@"de-AT", @"fr"]]
            isEqual:@"Hallo"]));
        CHECK(([[bundle localizedStringForKey:@"hello" value:nil table:nil localizations:@[@"es", @"fr-CA"]]
            isEqual:@"Bonjour"]));
        CHECK([[bundle localizedStringForKey:@"hello" value:@"empty" table:nil localizations:@[]] isEqual:@"empty"]);
        NSString *files = [bundle localizedStringForKey:@"files" value:nil table:nil localizations:@[@"de"]];
        CHECK(([[NSString localizedStringWithFormat:files, 2] isEqual:@"2 Dateien"]));
        CFStringRef translated = CFBundleCopyLocalizedStringForLocalizations(
            (__bridge CFBundleRef)bundle, CFSTR("hello"), NULL, NULL, (__bridge CFArrayRef)@[@"de"]);
        CHECK([(__bridge_transfer NSString *)translated isEqual:@"Hallo"]);
        if (localizationOnly) {
            CHECK([fm removeItemAtPath:root error:NULL]);
            puts("foundation-bundle: explicit localization, fallback, plural and CF ownership");
            return 0;
        }
        CHECK([NSBundle bundleWithIdentifier:@"test.mine.bundle"] == bundle &&
              [bundle URLForResource:@"Localizable" withExtension:@"strings"].isFileURL);
        CHECK(NSBundle.mainBundle.loaded &&
              [fm isExecutableFileAtPath:NSBundle.mainBundle.executablePath]);
        NSError *error = nil;
        CHECK(![bundle loadAndReturnError:&error] && error.code == 3584);
        NSString *suite = @"mine.test/文件";
        NSUserDefaults *prefs = [[NSUserDefaults alloc] initWithSuiteName:suite];
        [prefs registerDefaults:@{@"mode" : @"initial"}];
        CHECK([[prefs stringForKey:@"mode"] isEqual:@"initial"]);
        [prefs setObject:@[ @"a", @"b" ] forKey:@"names"];
        [prefs setInteger:17 forKey:@"n"];
        CHECK([prefs synchronize]);
        NSUserDefaults *another = [[NSUserDefaults alloc] initWithSuiteName:suite];
        CHECK([another integerForKey:@"n"] == 17 &&
              [another stringArrayForKey:@"names"].count == 2);
        [prefs setPersistentDomain:@{@"mode" : @"extra"} forName:@"more"];
        [prefs addSuiteNamed:@"more"];
        CHECK([[prefs stringForKey:@"mode"] isEqual:@"extra"]);
        [prefs setObject:@"local" forKey:@"mode"];
        [prefs removeSuiteNamed:@"more"];
        CHECK([prefs.dictionaryRepresentation[@"mode"] isEqual:@"local"]);
        [prefs setVolatileDomain:@{@"mode" : @"command"} forName:NSArgumentDomain];
        CHECK([[prefs stringForKey:@"mode"] isEqual:@"command"]);
        [prefs removeVolatileDomainForName:NSArgumentDomain];
        [prefs removeObjectForKey:@"mode"];
        CHECK([[prefs stringForKey:@"mode"] isEqual:@"initial"]);
        CHECK([prefs.persistentDomainNames containsObject:suite]);
        NSString *store = [root stringByAppendingPathComponent:
                                    @"mine/preferences/mine.test%2F%E6%96%87%E4%BB%B6.plist"];
        CHECK([[[NSDictionary dictionaryWithContentsOfFile:store] objectForKey:@"n"] intValue] ==
              17);
        [prefs removePersistentDomainForName:suite];
        CHECK([another persistentDomainForName:suite] == nil);
        CHECK([fm removeItemAtPath:root error:NULL]);
    }
    puts("foundation-bundle:metadata localized-strings main-image XDG defaults suites persistence");
    return 0;
}
