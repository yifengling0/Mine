/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface State : NSObject
@property NSInteger level;
@property int commands;
- (void)command:(id)sender;
@end
@implementation State
- (void)command:(id)sender {
    self.commands++;
}
@end
int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        State *buttonTarget = [State new];
        NSImage *icon = [[NSImage alloc] initWithSize:NSMakeSize(18, 18)];
        NSButton *imageButton = [NSButton buttonWithImage:icon target:buttonTarget action:@selector(command:)];
        NSButton *labelButton = [NSButton buttonWithTitle:@"Open" image:icon target:buttonTarget action:@selector(command:)];
        CHECK(imageButton.image == icon && imageButton.imagePosition == NSImageOnly && !imageButton.title.length);
        CHECK(labelButton.image == icon && labelButton.imagePosition == NSImageLeading && [labelButton.title isEqual:@"Open"]);
        CHECK(NSWidth(imageButton.frame) >= 18 && NSWidth(labelButton.frame) >= NSWidth(imageButton.frame));
        [imageButton performClick:nil];
        [labelButton performClick:nil];
        CHECK(buttonTarget.commands == 2);
        State *state = [State new];
        state.level = 1;
        NSButton *check = [NSButton checkboxWithTitle:@"Enable"
                                               target:state
                                               action:@selector(command:)];
        [check bind:NSValueBinding toObject:state withKeyPath:@"level" options:nil];
        CHECK(check.state == 1 &&
              [check infoForBinding:NSValueBinding][NSObservedObjectKey] == state);
        [check performClick:nil];
        CHECK(check.state == 0 && state.level == 0 && state.commands == 1);
        state.level = 1;
        CHECK(check.state == 1);
        [check unbind:NSValueBinding];
        state.level = 0;
        CHECK(check.state == 1);
        [check bind:NSEnabledBinding
               toObject:state
            withKeyPath:@"level"
                options:@{NSValueTransformerNameBindingOption : NSNegateBooleanTransformerName}];
        CHECK(check.enabled);
        state.level = 1;
        CHECK(!check.enabled);
        [check performClick:nil];
        CHECK(state.commands == 1);
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@"commands"];
        NSMenuItem *item = [menu addItemWithTitle:@"Invoke"
                                           action:@selector(command:)
                                    keyEquivalent:@"k"];
        item.target = state;
        item.tag = 18;
        app.mainMenu = menu;
        [menu update];
        CHECK(item.enabled && [menu itemWithTag:18] == item);
        NSEvent *e = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                      location:NSZeroPoint
                                 modifierFlags:NSEventModifierFlagCommand
                                     timestamp:0
                                  windowNumber:0
                                       context:nil
                                    characters:@"k"
                   charactersIgnoringModifiers:@"k"
                                     isARepeat:NO
                                       keyCode:40];
        [app sendEvent:e];
        CHECK(state.commands == 2);
        NSMenu *copy = [menu copy];
        CHECK(copy != menu && [copy itemAtIndex:0] != item && [copy performKeyEquivalent:e] &&
              state.commands == 3);
        NSFont *font = [NSFont systemFontOfSize:19];
        CHECK(font.numberOfGlyphs > 2 && font.ascender > 0 && font.descender <= 0 &&
              font.fontName.length);
        CHECK([NSFont toolTipsFontOfSize:0].pointSize == 11);
        CHECK([NSFont toolTipsFontOfSize:15].pointSize == 15);
        NSSize small = [@"office" sizeWithAttributes:@{NSFontAttributeName : font}];
        NSSize large =
            [@"office" sizeWithAttributes:@{NSFontAttributeName : [NSFont systemFontOfSize:38]}];
        // Text metrics grow with the point size. Widths stay within a wider
        // band because host system families expose optical-size instances
        // (SFNS_19opsz/SFNS_38opsz): the large design is deliberately tighter.
        // Height is purely linear and catches a real scaling failure.
        CHECK(small.width > 0 && large.width > 1.6 * small.width &&
              large.width < 2.4 * small.width &&
              large.height > 1.8 * small.height && large.height < 2.2 * small.height);
        CHECK([NSFont fontWithName:@"MineMissingFont-928174" size:12] == nil);
        [check unbind:NSEnabledBinding];
    }
    puts("appkit-controls:binding feedback transformation menu action shaped-font");
    return 0;
}
