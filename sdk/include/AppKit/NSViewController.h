/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSNib.h>
#import <AppKit/NSView.h>
@class NSStoryboard;
@interface NSViewController : NSResponder
- (instancetype)initWithNibName:(NSNibName)name bundle:(NSBundle *)bundle;
- (instancetype)initWithCoder:(NSCoder *)coder;
@property(readonly, copy) NSNibName nibName;
@property(readonly, retain) NSBundle *nibBundle;
@property(readonly, retain) NSStoryboard *storyboard;
@property(retain) NSView *view;
@property(readonly, getter=isViewLoaded) BOOL viewLoaded;
@property NSSize preferredContentSize;
@property(copy) NSString *title;
@property(retain) id representedObject;
@property(readonly, weak) NSViewController *parentViewController;
@property(readonly, copy) NSArray<NSViewController *> *childViewControllers;
- (void)addChildViewController:(NSViewController *)child;
- (void)insertChildViewController:(NSViewController *)child atIndex:(NSInteger)index;
- (void)removeChildViewControllerAtIndex:(NSInteger)index;
- (void)removeFromParentViewController;
- (void)loadView;
- (void)viewDidLoad;
- (void)viewWillAppear;
- (void)viewDidAppear;
- (void)viewWillDisappear;
- (void)viewDidDisappear;
- (void)viewWillLayout;
- (void)viewDidLayout;
- (void)updateViewConstraints;
@end
