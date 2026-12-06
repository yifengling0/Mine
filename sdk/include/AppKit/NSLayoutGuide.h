/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSLayoutConstraint.h>
#import <Foundation/NSCoder.h>

@interface NSLayoutGuide : NSObject <NSCoding, NSUserInterfaceItemIdentification>
@property(readonly) NSRect frame;
@property(weak) NSView *owningView;
@property(nonatomic, copy) NSUserInterfaceItemIdentifier identifier;
@property(readonly) NSLayoutXAxisAnchor *leadingAnchor, *trailingAnchor, *leftAnchor, *rightAnchor, *centerXAnchor;
@property(readonly) NSLayoutYAxisAnchor *topAnchor, *bottomAnchor, *centerYAnchor;
@property(readonly) NSLayoutDimension *widthAnchor, *heightAnchor;
@end

@interface NSView (NSLayoutGuideSupport)
@property(readonly, copy) NSArray<NSLayoutGuide *> *layoutGuides;
- (void)addLayoutGuide:(NSLayoutGuide *)guide;
- (void)removeLayoutGuide:(NSLayoutGuide *)guide;
@end
