/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
@interface EditDelegate : NSObject <NSTextFieldDelegate>
@property int begin, change, end, actions;
@end
@implementation EditDelegate
- (void)controlTextDidBeginEditing:(NSNotification *)n {
    CHECK(n.userInfo[@"NSFieldEditor"]);
    self.begin++;
}
- (void)controlTextDidChange:(NSNotification *)n {
    self.change++;
}
- (void)controlTextDidEndEditing:(NSNotification *)n {
    self.end++;
}
- (void)commit:(id)sender {
    CHECK([sender currentEditor] == nil);
    self.actions++;
}
@end
static NSEvent *key(NSWindow *w, unsigned code, NSString *s, NSUInteger flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:flags
                           timestamp:1
                        windowNumber:w.windowNumber
                             context:nil
                          characters:s
         charactersIgnoringModifiers:s
                           isARepeat:NO
                             keyCode:code];
}
int main(void) {
    @try {
        @autoreleasepool {
            NSString *graphemes = @"e\u0301🧑‍🔬";
            NSRange acute = [graphemes rangeOfComposedCharacterSequenceAtIndex:1];
            CHECK(acute.location == 0 && acute.length == 2);
            NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 160, 40)];
            text.string = graphemes;
            [text moveToEndOfDocument:nil];
            [text deleteBackward:nil];
            CHECK([text.string isEqual:@"e\u0301"]);
            [text deleteBackward:nil];
            CHECK(!text.string.length);
            [text insertText:@"hi"];
            [text setMarkedText:@"う"
                   selectedRange:NSMakeRange(1, 0)
                replacementRange:NSMakeRange(NSNotFound, 0)];
            CHECK(text.hasMarkedText && text.markedRange.location == 2);
            [text setMarkedText:@"うみ"
                   selectedRange:NSMakeRange(2, 0)
                replacementRange:NSMakeRange(NSNotFound, 0)];
            [text insertText:@"海" replacementRange:NSMakeRange(NSNotFound, 0)];
            CHECK([text.string isEqual:@"hi海"] && !text.hasMarkedText &&
                  text.selectedRange.location == 3);
            NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 50)
                                                      styleMask:0
                                                        backing:NSBackingStoreBuffered
                                                          defer:YES];
            w.releasedWhenClosed = NO;
            NSTextField *field = [NSTextField textFieldWithString:@"before"];
            [w.contentView addSubview:field];
            field.frame = NSMakeRect(0, 0, 150, 30);
            EditDelegate *delegate = [EditDelegate new];
            field.delegate = delegate;
            field.target = delegate;
            field.action = @selector(commit:);
            field.cell.tag = 12;
            NSCell *other = [NSCell new];
            [field selectCell:other];
            CHECK(field.cell.state == NSControlStateValueOff && other.state == NSControlStateValueOff);
            [field selectCell:field.cell];
            CHECK(field.selectedCell == field.cell && field.selectedTag == 12);
            CHECK(field.cell.state == NSControlStateValueOn && [field.stringValue isEqual:@"before"]);
            CHECK(![w fieldEditor:NO forObject:field]);
            [field selectText:nil];
            NSTextView *edit = (NSTextView *)field.currentEditor;
            CHECK(edit && w.firstResponder == edit && edit.selectedRange.length == 6 &&
                  delegate.begin == 1);
            [w sendEvent:key(w, 0, @"A", 0)];
            [field selectCell:field.cell];
            CHECK(w.firstResponder == edit && [edit.string isEqual:@"A"]);
            [w sendEvent:key(w, 0, @"🧪", 0)];
            CHECK([edit.string isEqual:@"A🧪"] && [field.stringValue isEqual:@"before"]);
            [w sendEvent:key(w, 51, @"\x7f", 0)];
            [w sendEvent:key(w, 36, @"\r", 0)];
            CHECK([field.stringValue isEqual:@"A"] && delegate.actions == 1 &&
                  delegate.change == 3 && delegate.end == 1 && w.firstResponder == w);
            NSNumberFormatter *formatter = [NSNumberFormatter new];
            formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            formatter.numberStyle = NSNumberFormatterDecimalStyle;
            field.formatter = formatter;
            field.objectValue = @12;
            [field selectText:nil];
            CHECK(field.currentEditor == edit);
            [edit insertText:@"bad"];
            CHECK(![w makeFirstResponder:nil] && w.firstResponder == edit);
            CHECK([field abortEditing] && [field.objectValue isEqual:@12]);
            [field selectText:nil];
            [edit insertText:@"53.5"];
            [w endEditingFor:field];
            CHECK([field.objectValue isKindOfClass:NSNumber.class] && field.doubleValue == 53.5);
            NSTextField *label = [NSTextField wrappingLabelWithString:@"multiple lines"];
            CHECK(!label.editable && !label.selectable && label.wraps &&
                  label.intrinsicContentSize.width > 0);
            NSTextFieldCell *labelCell = (NSTextFieldCell *)label.cell;
            labelCell.scrollable = YES;
            CHECK(labelCell.scrollable && !labelCell.wraps);
            NSTextFieldCell *copy = [labelCell copy];
            CHECK(copy.scrollable && !copy.wraps);
            labelCell.wraps = YES;
            CHECK(labelCell.wraps && !labelCell.scrollable);

            NSTextField *title = [NSTextField labelWithString:@"Document title"];
            title.frame = NSMakeRect(0, 0, 20, 20);
            NSPoint titlePoint = [title convertPoint:NSMakePoint(7, 7) toView:nil];
            CHECK(![title mineToolTipAtWindowPoint:titlePoint]);
            title.allowsExpansionToolTips = YES;
            CHECK([[title mineToolTipAtWindowPoint:titlePoint] isEqual:title.stringValue]);
            [title sizeToFit];
            CHECK(![title mineToolTipAtWindowPoint:titlePoint]);
            [w close];
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s: %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("appkit-editing:field editor composition graphemes validation actions notifications");
    return 0;
}
