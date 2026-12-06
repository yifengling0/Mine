/* SPDX-License-Identifier: MIT */
#pragma once
#import <objc/NSObject.h>

@interface WKPreferences : NSObject
@property(nonatomic) double minimumFontSize;
@property(nonatomic) BOOL javaScriptCanOpenWindowsAutomatically;
@property(nonatomic) BOOL javaScriptEnabled;
@property(nonatomic, getter=isElementFullscreenEnabled) BOOL elementFullscreenEnabled;
@end
