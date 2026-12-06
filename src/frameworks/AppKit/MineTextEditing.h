/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSTextField.h>
#import <AppKit/NSWindow.h>
@interface NSWindow (MineFieldEditing)
- (BOOL)mineCanContinueFieldEditing;
@end
@interface NSTextField (MineFieldEditing)
- (BOOL)mineActivateEditor:(NSWindow *)window;
- (void)mineModified:(NSTextView *)editor;
- (BOOL)mineUpdatesValueWhileEditing;
- (BOOL)mineEndEditing:(NSTextView *)editor;
- (void)mineSubmit:(NSTextView *)editor;
- (void)mineTraverse:(NSTextView *)editor forward:(BOOL)forward;
- (void)mineDidEndEditing;
- (BOOL)mineHandleEditingEvent:(NSEvent *)event;
@end
@interface NSTextView (MineFieldEditing)
- (void)mineSetFieldOwner:(NSTextField *)field;
- (NSTextField *)mineFieldOwner;
- (NSUInteger)mineIndexAtPoint:(NSPoint)point;
@end

@interface NSTextFieldCell (MineDisplayedValue)
- (NSAttributedString *)mineDisplay;
- (void)mineDrawTextInBounds:(NSRect)bounds inView:(NSView *)view;
@end
@interface NSTextView (MineDisplayedValue)
- (NSAttributedString *)mineDisplayedRange:(NSRange)range;
- (NSRange)mineNewlineInRange:(NSRange)range;
@end
@interface NSTextView (MineTextLayout)
- (void)mineTextLayoutChanged;
- (void)mineAttachTextContainer:(NSTextContainer *)container;
@end
@interface MineSecureFieldEditor : NSTextView
@end
