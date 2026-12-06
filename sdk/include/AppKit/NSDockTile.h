/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class NSView;

@interface NSDockTile : NSObject
@property(readonly) NSSize size;
@property(retain, nullable) NSView *contentView;
@property(nonatomic) BOOL showsApplicationBadge;
@property(copy, nullable) NSString *badgeLabel;
@property(readonly, nullable) id owner;
- (void)display;
@end
