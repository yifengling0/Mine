/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "../Foundation/MineArchive.h"
#import "../Foundation/MineKeyValue.h"
#import "AppKitPrivate.h"
#import <AppKit/NSNib.h>
#import <AppKit/NSNibOutletConnector.h>
#import <AppKit/NSLayoutGuide.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
NSString *const NSNibOwner = @"NSOwner", *const NSNibTopLevelObjects = @"NSTopLevelObjects";
static char nibBundleKey;
static id field(NSCoder *c, NSString *key) {
    return [c decodeObjectForKey:key];
}
static id tableCollaborator(NSKeyedUnarchiver *decoder,id reference) {
    id value=[decoder mineDecodeReference:reference];
    // IB also writes an explicit "$null" record for unset table collaborators.
    // This is a role-specific placeholder; ordinary string payloads retain it.
    if(value==NSNull.null || ([value isKindOfClass:NSString.class] && [value isEqual:@"$null"]))return nil;
    return value;
}
static void archiveError(NSString *msg) {
    mineRaise(NSInvalidUnarchiveOperationException, msg);
}
static NSRect viewRect(NSCoder *coder) {
    if ([coder containsValueForKey:@"NSFrame"])
        return [coder decodeRectForKey:@"NSFrame"];
    NSSize size = [coder decodeSizeForKey:@"NSFrameSize"];
    return NSMakeRect(0, 0, size.width, size.height);
}
@implementation NSObject (NSNibAwaking)
- (void)awakeFromNib {
}
@end
@implementation NSView (MineNibView)
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [self initWithFrame:viewRect(c)])) {
        if ([c containsValueForKey:@"NSBounds"])
            self.bounds = [c decodeRectForKey:@"NSBounds"];
        if ([c containsValueForKey:@"NSvFlags"]) {
            NSUInteger flags = [c decodeIntegerForKey:@"NSvFlags"];
            self.autoresizingMask = flags & 63;
            self.autoresizesSubviews = (flags & 256) != 0;
            self.hidden = (flags & 0x80000000U) != 0;
        }
        // The presence of this field marks a layer-enabled view. Its boolean
        // distinguishes a layer tree host from an ordinary layer-backed view;
        // false is therefore still layer-backed, unlike an absent field.
        if ([c containsValueForKey:@"NSViewIsLayerTreeHost"])
            self.wantsLayer = YES;
        if([c containsValueForKey:@"NSDoNotTranslateAutoresizingMask"])
            self.translatesAutoresizingMaskIntoConstraints=![c decodeBoolForKey:@"NSDoNotTranslateAutoresizingMask"];
        if([c containsValueForKey:@"NSHuggingPriority"]) {
            NSSize priority=[c decodeSizeForKey:@"NSHuggingPriority"];
            [self setContentHuggingPriority:priority.width forOrientation:NSLayoutConstraintOrientationHorizontal];
            [self setContentHuggingPriority:priority.height forOrientation:NSLayoutConstraintOrientationVertical];
        }
        if([c containsValueForKey:@"NSAntiCompressionPriority"]) {
            NSSize priority=[c decodeSizeForKey:@"NSAntiCompressionPriority"];
            [self setContentCompressionResistancePriority:priority.width forOrientation:NSLayoutConstraintOrientationHorizontal];
            [self setContentCompressionResistancePriority:priority.height forOrientation:NSLayoutConstraintOrientationVertical];
        }
        NSString *identifier=field(c,@"NSReuseIdentifierKey");
        if(identifier && ![identifier isKindOfClass:NSString.class])archiveError(@"Invalid reusable view identifier");
        if(identifier)self.identifier=identifier;
        for (NSView *child in field(c, @"NSSubviews")) {
            if (![child isKindOfClass:NSView.class])
                archiveError(@"Invalid child view in nib");
            [self addSubview:child];
        }
        for (NSLayoutGuide *guide in field(c, @"NSViewLayoutGuides")) {
            if (![guide isKindOfClass:NSLayoutGuide.class])
                archiveError(@"Invalid layout guide in nib");
            [self addLayoutGuide:guide];
        }
    }
    return self;
}
@end
// Interface Builder stores gravity groups separately from the stack's
// ordinary view hierarchy in compact archives.
@interface MineNibStackContainer : NSView
@property(copy) NSArray *arranged;
@end
@implementation MineNibStackContainer
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) self.arranged=field(coder,@"NSStackViewContainerNonDroppedViews");
    return self;
}
- (void)dealloc { [_arranged release]; [super dealloc]; }
@end
@implementation NSStackView (MineNibStack)
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!(self=[super initWithCoder:coder])) return nil;
    if ([coder containsValueForKey:@"NSStackViewOrientation"]) self.orientation=[coder decodeIntegerForKey:@"NSStackViewOrientation"];
    if ([coder containsValueForKey:@"NSStackViewAlignment"]) self.alignment=[coder decodeIntegerForKey:@"NSStackViewAlignment"];
    if ([coder containsValueForKey:@"NSStackViewSpacing"]) self.spacing=[coder decodeDoubleForKey:@"NSStackViewSpacing"];
    if ([coder containsValueForKey:@"NSStackViewdistribution"]) self.distribution=[coder decodeIntegerForKey:@"NSStackViewdistribution"];
    if ([coder containsValueForKey:@"NSStackViewDetachesHiddenViews"]) self.detachesHiddenViews=[coder decodeBoolForKey:@"NSStackViewDetachesHiddenViews"];
    self.edgeInsets=NSEdgeInsetsMake([coder decodeDoubleForKey:@"NSStackViewEdgeInsets.top"],
        [coder decodeDoubleForKey:@"NSStackViewEdgeInsets.left"],[coder decodeDoubleForKey:@"NSStackViewEdgeInsets.bottom"],
        [coder decodeDoubleForKey:@"NSStackViewEdgeInsets.right"]);
    NSArray *groups=@[@"NSStackViewBeginningContainer",@"NSStackViewMiddleContainer",@"NSStackViewEndContainer"];
    BOOL grouped=NO;
    for (NSUInteger i=0;i<groups.count;++i) {
        MineNibStackContainer *container=field(coder,groups[i]);
        if (!container) continue;
        grouped=YES;
        if (![container isKindOfClass:MineNibStackContainer.class]) archiveError(@"Invalid nib stack container");
        if (container.arranged) [self setViews:container.arranged inGravity:i+1];
    }
    if (!grouped) for (NSView *view in self.subviews) [self addArrangedSubview:view];
    return self;
}
@end
@implementation NSControl (MineNibControl)
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) {
        NSCell *cell = field(c, @"NSCell");
        if (cell) {
            self.cell = cell;
        }
        if ([c containsValueForKey:@"NSControlTextAlignment"])
            self.alignment=[c decodeIntegerForKey:@"NSControlTextAlignment"];
        // Newer text-field archives also store these settings on the view.
        // Apply their explicit values after restoring the cell's packed flags.
        if ([self isKindOfClass:NSTextField.class]) {
            NSTextField *text=(NSTextField *)self;
            if ([c containsValueForKey:@"NSControlUsesSingleLineMode"])
                text.usesSingleLineMode=[c decodeBoolForKey:@"NSControlUsesSingleLineMode"];
            if ([c containsValueForKey:@"NSControlLineBreakMode"])
                text.lineBreakMode=[c decodeIntegerForKey:@"NSControlLineBreakMode"];
        }
        if ([c containsValueForKey:@"NSTag"])
            self.tag = [c decodeIntegerForKey:@"NSTag"];
        if (!cell && [c containsValueForKey:@"NSEnabled"])
            self.enabled = [c decodeBoolForKey:@"NSEnabled"];
    }
    return self;
}
@end
@implementation NSCell (MineNibCell)
- (instancetype)initWithCoder:(NSCoder *)c {
    id content = field(c, @"NSContents");
    if ((self = [self init])) {
        if (content)
            self.objectValue = content;
        NSFormatter *formatter = field(c, @"NSFormatter");
        if (formatter) {
            if (![formatter isKindOfClass:NSFormatter.class])
                archiveError(@"Invalid cell formatter in nib");
            self.formatter = formatter;
        }
        NSFont *font = field(c, @"NSSupport");
        if ([font isKindOfClass:NSFont.class])
            self.font = font;
        if ([c containsValueForKey:@"NSCellFlags"]) {
            NSUInteger flags = [c decodeIntegerForKey:@"NSCellFlags"];
            self.enabled = !(flags & 0x20000000U);
            self.editable = (flags & 0x10000000U) != 0;
            self.highlighted = (flags & 0x40000000U) != 0;
            self.bezeled = (flags & 0x00400000U) != 0;
            self.scrollable = (flags & 0x00100000U) != 0;
            // Archived continuous/action-on-drag bits differ from the live
            // NSCell ivar layout. Restore tracking before connecting actions.
            self.continuous = (flags & 0x00080100U) != 0;
        }
        // MIT Cocotron 9cda7d719428 NSCell.m documents this packed size field.
        // It is independent of the archived font and line-break/alignment bits.
        if ([c containsValueForKey:@"NSCellFlags2"]) {
            NSUInteger flags=[c decodeIntegerForKey:@"NSCellFlags2"];
            self.controlSize=(flags&0x000e0000U)>>17;
            self.alignment=(flags>>26)&7;
        }
        if ([c containsValueForKey:@"NSState"])
            self.state = [c decodeIntegerForKey:@"NSState"];
    }
    return self;
}
@end
@implementation NSActionCell (MineNibActionCell)
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super initWithCoder:coder]) && [coder containsValueForKey:@"NSTag"])
        self.tag=[coder decodeIntegerForKey:@"NSTag"];
    return self;
}
@end
@interface MineNibButtonImageSource : NSObject
@property NSButtonType type;
@end
@implementation MineNibButtonImageSource
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSString *name=field(coder,@"NSImageName");
    if((self=[super init])){
        if([name isEqual:@"NSSwitch"])_type=NSButtonTypeSwitch;
        else if([name isEqual:@"NSRadioButton"])_type=NSButtonTypeRadio;
        else { [self release];archiveError([NSString stringWithFormat:@"Unsupported button image source %@",name]); }
    }return self;
}
@end
@implementation NSButtonCell (MineNibButton)
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) {
        id title = field(c, @"NSContents");
        if ([title isKindOfClass:NSString.class])
            self.title = title;
        NSString *alt = field(c, @"NSAlternateContents");
        if ([alt isKindOfClass:NSString.class])
            self.alternateTitle = alt;
        id normal=field(c,@"NSNormalImage"),alternate=field(c,@"NSAlternateImage");
        if([normal isKindOfClass:MineNibButtonImageSource.class])self.buttonType=[(MineNibButtonImageSource *)normal type];else self.image=normal;
        if([alternate isKindOfClass:MineNibButtonImageSource.class])self.buttonType=[(MineNibButtonImageSource *)alternate type];else self.alternateImage=alternate;
        if([c containsValueForKey:@"NSAuxButtonType"])
            self.buttonType=[c decodeIntegerForKey:@"NSAuxButtonType"];
        // Field layout reference (MIT; independent Mine decoding/drawing):
        // https://github.com/cjwl/cocotron/blob/9cda7d719428a8ff940b134e391e511104ee0b5d/AppKit/NSButtonCell.m
        // Type defaults precede explicit archived appearance/state properties.
        if([c containsValueForKey:@"NSButtonFlags"]) {
            NSUInteger flags=[c decodeIntegerForKey:@"NSButtonFlags"];
            self.highlightsBy=((flags&0x80000000U) ? NSPushInCellMask : 0)|
                ((flags&0x08000000U) ? NSContentsCellMask : 0)|
                ((flags&0x04000000U) ? NSChangeBackgroundCellMask : 0)|
                ((flags&0x02000000U) ? NSChangeGrayCellMask : 0);
            self.showsStateBy=((flags&0x40000000U) ? NSContentsCellMask : 0)|
                ((flags&0x20000000U) ? NSChangeBackgroundCellMask : 0)|
                ((flags&0x10000000U) ? NSChangeGrayCellMask : 0);
            self.bordered=(flags&0x00800000U)!=0;
            self.transparent=(flags&0x00008000U)!=0;
            self.imageDimsWhenDisabled=(flags&0x00002000U)==0;
            NSCellImagePosition position=NSNoImage;
            if((flags&0x00480000U)==0x00400000U)position=NSImageOnly;
            else if((flags&0x00480000U)==0x00480000U)position=NSImageOverlaps;
            else switch(flags&0x00380000U) {
                case 0x00380000U:position=NSImageLeft;break;
                case 0x00280000U:position=NSImageRight;break;
                case 0x00180000U:position=NSImageBelow;break;
                case 0x00080000U:position=NSImageAbove;break;
            }
            self.imagePosition=position;
        }
        if([c containsValueForKey:@"NSButtonFlags2"]) {
            NSUInteger flags=[c decodeIntegerForKey:@"NSButtonFlags2"];
            NSUInteger style=(flags&7)|((flags&0x20U)>>2);
            if(style==0)style=NSTexturedSquareBezelStyle;
            else if(style==3)style=NSTexturedRoundedBezelStyle;
            else if(style==4)style=NSRoundRectBezelStyle;
            self.bezelStyle=style;
            self.showsBorderOnlyWhileMouseInside=(flags&8)!=0;
            const NSImageScaling scaling[]={NSImageScaleNone,NSImageScaleProportionallyUpOrDown,
                NSImageScaleProportionallyDown,NSImageScaleAxesIndependently};
            self.imageScaling=scaling[(flags>>6)&3];
            self.keyEquivalentModifierMask=flags>>8;
        }
        if([c containsValueForKey:@"NSCellFlags2"])
            self.allowsMixedState=([c decodeIntegerForKey:@"NSCellFlags2"]&0x01000000U)!=0;
        if([c containsValueForKey:@"NSCellFlags"]) {
            NSUInteger flags=[c decodeIntegerForKey:@"NSCellFlags"];
            self.bezeled=(flags&0x00400000U)!=0;
            self.state=(flags&0x80000000U) ? NSControlStateValueOn : NSControlStateValueOff;
        } else self.state=NSControlStateValueOff;
        if([c containsValueForKey:@"NSState"])self.state=[c decodeIntegerForKey:@"NSState"];
        NSString *key = field(c, @"NSKeyEquivalent");
        if (key)
            self.keyEquivalent = key;
    }
    return self;
}
@end
@implementation NSMenu (MineNibMenu)
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [self initWithTitle:field(c, @"NSTitle") ?: @""])) {
        NSString *identifier=field(c,@"NSMenuIdentifier");
        if(identifier && ![identifier isKindOfClass:NSString.class])archiveError(@"Invalid menu identifier");
        self.identifier=identifier;
        if ([c containsValueForKey:@"NSFont"]) self.font=field(c,@"NSFont");
        for (NSMenuItem *item in field(c, @"NSMenuItems"))
            [self addItem:item];
        if ([c containsValueForKey:@"NSNoAutoenable"])
            self.autoenablesItems = ![c decodeBoolForKey:@"NSNoAutoenable"];
        if ([c containsValueForKey:@"NSShowsStateColumn"])
            self.showsStateColumn = [c decodeBoolForKey:@"NSShowsStateColumn"];
        if ([c containsValueForKey:@"NSMinimumWidth"])
            self.minimumWidth = [c decodeDoubleForKey:@"NSMinimumWidth"];
        NSString *name = field(c, @"NSName");
        if ([name isEqual:@"_NSMainMenu"])
            NSApplication.sharedApplication.mainMenu = self;
        else if ([name isEqual:@"_NSHelpMenu"])
            NSApplication.sharedApplication.helpMenu = self;
    }
    return self;
}
@end
@implementation NSMenuItem (MineNibItem)
- (instancetype)initWithCoder:(NSCoder *)c {
    NSString *action = field(c, @"NSAction");
    if ([c containsValueForKey:@"NSIsSeparator"] && [c decodeBoolForKey:@"NSIsSeparator"]) {
        Class cls = self.class;
        [self release];
        self = [[cls separatorItem] retain];
    } else {
        self = [self initWithTitle:field(c, @"NSTitle") ?: @""
                           action:action ? NSSelectorFromString(action) : NULL
                    keyEquivalent:field(c, @"NSKeyEquiv") ?: @""];
    }
    if (self) {
        if ([c decodeBoolForKey:@"NSIsSectionHeader"]) [self mineMarkAsSectionHeader];
        NSString *identifier=field(c,@"NSUserInterfaceItemIdentifier");
        if(identifier && ![identifier isKindOfClass:NSString.class])archiveError(@"Invalid menu item identifier");
        self.identifier=identifier;
        self.target = field(c, @"NSTarget");
        self.submenu = field(c, @"NSSubmenu");
        if ([c containsValueForKey:@"NSTag"])
            self.tag = [c decodeIntegerForKey:@"NSTag"];
        if ([c containsValueForKey:@"NSIsDisabled"])
            self.enabled = ![c decodeBoolForKey:@"NSIsDisabled"];
        if ([c containsValueForKey:@"NSState"]) self.state=[c decodeIntegerForKey:@"NSState"];
        if ([c containsValueForKey:@"NSKeyEquivModMask"]) self.keyEquivalentModifierMask=[c decodeIntegerForKey:@"NSKeyEquivModMask"];
        if ([c containsValueForKey:@"NSIndent"]) self.indentationLevel=[c decodeIntegerForKey:@"NSIndent"];
        if ([c containsValueForKey:@"NSIsHidden"]) self.hidden=[c decodeBoolForKey:@"NSIsHidden"];
        if ([c containsValueForKey:@"NSIsAlternate"]) self.alternate=[c decodeBoolForKey:@"NSIsAlternate"];
        if ([c containsValueForKey:@"NSAllowsKeyEquivalentWhenHidden"]) self.allowsKeyEquivalentWhenHidden=[c decodeBoolForKey:@"NSAllowsKeyEquivalentWhenHidden"];
        if ([c containsValueForKey:@"NSToolTip"]) self.toolTip=field(c,@"NSToolTip");
        if ([c containsValueForKey:@"NSRepresentedObject"]) self.representedObject=field(c,@"NSRepresentedObject");
        if ([c containsValueForKey:@"NSImage"]) self.image=field(c,@"NSImage");
        if ([c containsValueForKey:@"NSView"]) self.view=field(c,@"NSView");
    }
    return self;
}
@end
@implementation NSWindow (MineNibWindow)
- (instancetype)initWithCoder:(NSCoder *)c {
    NSRect r = [c decodeRectForKey:@"NSWindowRect"];
    NSUInteger style = [c decodeIntegerForKey:@"NSWindowStyleMask"];
    if ((self = [self initWithContentRect:r
                                styleMask:style
                                  backing:NSBackingStoreBuffered
                                    defer:YES])) {
        if ([c containsValueForKey:@"NSWTFlags"])
            self.releasedWhenClosed = !((uint32_t)[c decodeInt32ForKey:@"NSWTFlags"] & 0x40000000U);
        // Older archives describe frame limits. Explicit content limits in
        // newer archives take precedence and must be ready before restoration.
        if ([c containsValueForKey:@"NSMinSize"])
            self.minSize=[c decodeSizeForKey:@"NSMinSize"];
        if ([c containsValueForKey:@"NSMaxSize"])
            self.maxSize=[c decodeSizeForKey:@"NSMaxSize"];
        if ([c containsValueForKey:@"NSWindowContentMinSize"])
            self.contentMinSize=[c decodeSizeForKey:@"NSWindowContentMinSize"];
        if ([c containsValueForKey:@"NSWindowContentMaxSize"])
            self.contentMaxSize=[c decodeSizeForKey:@"NSWindowContentMaxSize"];
        NSString *title = field(c, @"NSWindowTitle") ?: field(c, @"NSTitle");
        if([c containsValueForKey:@"NSWindowIsRestorable"])self.restorable=[c decodeBoolForKey:@"NSWindowIsRestorable"];
        if (title)
            self.title = title;
        NSView *v = field(c, @"NSWindowView") ?: field(c, @"NSContentView");
        if (v)
            self.contentView = v;
        NSString *autosave=field(c,@"NSFrameAutosaveName");
        if(autosave.length)[self setFrameAutosaveName:autosave];
    }
    return self;
}
@end
@implementation NSNibConnector
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        self.source = field(coder, @"NSSource");
        self.destination = field(coder, @"NSDestination");
        self.label = field(coder, @"NSLabel");
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.source forKey:@"NSSource"];
    [coder encodeObject:self.destination forKey:@"NSDestination"];
    [coder encodeObject:self.label forKey:@"NSLabel"];
}
- (void)establishConnection {
    // The base connector describes endpoints; subclasses establish the link.
}
- (void)replaceObject:(id)oldObject withObject:(id)newObject {
    if (self.source == oldObject) self.source = newObject;
    if (self.destination == oldObject) self.destination = newObject;
}
- (void)dealloc {
    [_source release];
    [_destination release];
    [_label release];
    [super dealloc];
}
@end
static char outletEncodingCode(const char *type) {
    while (*type && strchr("rnNoORV", *type)) ++type;
    return *type;
}

@implementation NSNibOutletConnector
- (void)establishConnection {
    id source = self.source;
    NSString *label = self.label;
    if (!source || !label.length) return;

    // AppKit outlet loading is separate from KVC: only the public setter or
    // an exactly named ivar is considered. Missing outlets remain unconnected.
    SEL setter = mineKeySelector(@"set", label, @":");
    BOOL responds = [source respondsToSelector:setter];
    Method method = responds ? class_getInstanceMethod(object_getClass(source), setter) : NULL;
    NSMethodSignature *signature = nil;
    if (responds && !method)
        signature = [source methodSignatureForSelector:setter];
    // A forwarding owner can advertise all outlet setters. Only invoke a
    // forwarded setter with a signature compatible with an object outlet.
    BOOL forwardedOutlet = NO;
    if (signature.numberOfArguments == 3 && outletEncodingCode(signature.methodReturnType) == 'v') {
        char receiver = outletEncodingCode([signature getArgumentTypeAtIndex:0]);
        char value = outletEncodingCode([signature getArgumentTypeAtIndex:2]);
        forwardedOutlet = (receiver == '@' || receiver == '#') &&
                          outletEncodingCode([signature getArgumentTypeAtIndex:1]) == ':' &&
                          (value == '@' || value == '#');
    }
    if (method || forwardedOutlet) {
        ((void (*)(id, SEL, id))objc_msgSend)(source, setter, self.destination);
        return;
    }
    Ivar ivar = class_getInstanceVariable(object_getClass(source), label.UTF8String);
    if (!ivar) {
        // Interface Builder owners may route an undeclared outlet key through
        // KVC's setValue:forUndefinedKey:. Only that hook is consulted here:
        // objects without the key still leave the outlet unconnected instead
        // of crashing the nib load.
        if ([source respondsToSelector:@selector(setValue:forKey:)]) {
            @try {
                [source setValue:self.destination forKey:label];
            } @catch (NSException *exception) {
                if (![exception.name isEqual:NSUndefinedKeyException]) @throw;
            }
        }
        return;
    }
    char type = outletEncodingCode(ivar_getTypeEncoding(ivar));
    if (type != '@' && type != '#')
        mineRaise(NSInvalidArgumentException, @"A nib outlet must refer to an object instance variable");

    // Setter dispatch already participates in automatic KVO. Direct ivar
    // connections need one explicit notification pair and runtime ownership.
    [source willChangeValueForKey:label];
    @try {
        object_setIvarWithStrongDefault(source, ivar, self.destination);
    } @catch (id exception) {
        mineAbortChange(source, label);
        @throw;
    }
    [source didChangeValueForKey:label];
}
@end
// Decode Interface Builder's model objects under archive-local class mappings.
// All outlets and actions are connected after the rest of the graph exists.
@interface MineNibConnection : NSNibConnector
- (void)connect;
@end
@implementation MineNibConnection
- (void)connect {
    // Decoding the source establishes IB's requested object order.
    [self establishConnection];
}
@end
@interface MineNibOutlet : NSNibOutletConnector @end
@implementation MineNibOutlet
- (void)connect {
    [self establishConnection];
}
@end
@interface MineNibAccessibilityAttribute : MineNibConnection @end
@implementation MineNibAccessibilityAttribute
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        self.source=field(coder,@"AXDestinationArchiveKey");
        self.label=field(coder,@"AXAttributeTypeArchiveKey");
        self.destination=field(coder,@"AXAttributeValueArchiveKey");
    }
    return self;
}
- (void)connect {
    if ([self.label isEqual:@"AXDescription"] && [self.source respondsToSelector:@selector(setAccessibilityLabel:)])
        [self.source setAccessibilityLabel:self.destination];
    else if ([self.label isEqual:@"AXHelp"] && [self.source respondsToSelector:@selector(setAccessibilityHelp:)])
        [self.source setAccessibilityHelp:self.destination];
    else if (self.source && self.label.length) [self.source accessibilitySetOverrideValue:self.destination forAttribute:self.label];
}
@end
@interface MineNibHelp : MineNibConnection @end
@implementation MineNibHelp
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        self.label=field(coder,@"NSFile");
        self.source=field(coder,@"NSMarker");
    }
    return self;
}
- (void)connect {
    if ([self.label isEqual:@"NSToolTipHelpKey"] && [self.destination respondsToSelector:@selector(setToolTip:)])
        [self.destination setToolTip:self.source];
    else if ([self.destination respondsToSelector:@selector(setAccessibilityHelp:)])
        [self.destination setAccessibilityHelp:self.source];
}
@end
@interface MineNibAction : MineNibConnection
@end
@implementation MineNibAction
- (void)connect {
    if (!self.source || !self.label.length)
        return;
    [self.source setTarget:self.destination];
    [self.source setAction:NSSelectorFromString(self.label)];
}
@end
@interface MineNibBinding : MineNibConnection
@property(copy) NSString *binding, *keyPath;
@property(copy) NSDictionary *options;
@end
@implementation MineNibBinding
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSNibBindingConnectorVersion"] &&
            [coder decodeIntegerForKey:@"NSNibBindingConnectorVersion"] != 2)
            archiveError(@"Unsupported nib binding connector version");
        self.binding = field(coder, @"NSBinding");
        self.keyPath = field(coder, @"NSKeyPath");
        self.options = field(coder, @"NSOptions");
        if (![self.binding isKindOfClass:NSString.class] || !self.binding.length ||
            ![self.keyPath isKindOfClass:NSString.class] || !self.keyPath.length ||
            (self.options && ![self.options isKindOfClass:NSDictionary.class]))
            archiveError(@"Invalid nib binding connector");
    }
    return self;
}
- (void)connect {
    if (!self.source || !self.destination)
        archiveError(@"Nib binding connector has no source or destination");
    [self.source bind:_binding toObject:self.destination withKeyPath:_keyPath options:_options];
}
- (void)dealloc { [_binding release];[_keyPath release];[_options release];[super dealloc]; }
@end
@interface MineNibRuntimeAttributes : MineNibConnection
@property(retain) NSArray *paths,*values;
@end
@implementation MineNibRuntimeAttributes
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super init])){
        self.source=field(coder,@"NSObject");self.paths=field(coder,@"NSKeyPaths");self.values=field(coder,@"NSValues");
        if(![self.paths isKindOfClass:NSArray.class] || ![self.values isKindOfClass:NSArray.class] || self.paths.count!=self.values.count)
            archiveError(@"Invalid runtime attribute connector");
    }return self;
}
- (void)connect {
    for(NSUInteger i=0;i<_paths.count;++i){
        NSString *path=_paths[i];if(![path isKindOfClass:NSString.class])archiveError(@"Invalid runtime attribute key path");
        [self.source setValue:_values[i] forKeyPath:path];
    }
}
- (void)dealloc { [_paths release];[_values release];[super dealloc]; }
@end
// A nib's Dock menu is retained as a real NSMenu with working targets/actions.
// Desktop taskbar integration is separate from this archive outlet.
@interface NSApplication (MineNibDockMenu)
- (NSMenu *)dockMenu;
- (void)setDockMenu:(NSMenu *)menu;
@end
@implementation NSApplication (MineNibDockMenu)
static char dockMenuKey;
- (NSMenu *)dockMenu { return objc_getAssociatedObject(self,&dockMenuKey); }
- (void)setDockMenu:(NSMenu *)menu { objc_setAssociatedObject(self,&dockMenuKey,menu,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
@end
@interface MineNibData : NSObject
@property(retain) NSArray *top, *connections, *all, *parents, *visible;
@property(retain) id owner;
@end
@implementation MineNibData
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super init])) {
        self.owner = field(c, @"NSRoot") ?: field(c, @"NSOwner");
        self.top = field(c, @"NSTopLevelObjects");
        self.all = field(c, @"NSObjectsKeys");
        self.parents = field(c, @"NSObjectsValues");
        self.connections = field(c, @"NSConnections");
        self.visible = field(c, @"NSVisibleWindows");
    }
    return self;
}
- (void)dealloc {
    [_top release];
    [_connections release];
    [_all release];
    [_parents release];
    [_visible release];
    [_owner release];
    [super dealloc];
}
@end
static void aliases(NSKeyedUnarchiver *u) {
    [u setClass:MineNibData.class forClassName:@"NSIBObjectData"];
    [u setClass:MineNibConnection.class forClassName:@"NSNibConnector"];
    [u setClass:MineNibOutlet.class forClassName:@"NSNibOutletConnector"];
    [u setClass:MineNibOutlet.class forClassName:@"NSNibOutletConnector2"];
    [u setClass:MineNibAccessibilityAttribute.class forClassName:@"NSNibAXAttributeConnector"];
    [u setClass:MineNibHelp.class forClassName:@"NSIBHelpConnector"];
    [u setClass:MineNibStackContainer.class forClassName:@"NSStackViewContainer"];
    [u setClass:MineNibAction.class forClassName:@"NSNibControlConnector"];
    [u setClass:MineNibBinding.class forClassName:@"NSNibBindingConnector"];
    [u setClass:NSWindow.class forClassName:@"NSWindowTemplate"];
    [u setClass:NSClassFromString(@"MineTableCornerView") forClassName:@"_NSCornerView"];
    [u setClass:MineNibButtonImageSource.class forClassName:@"NSButtonImageSource"];
    // This private archive class is a table with the combo cell as its real
    // data source/delegate; use the existing table implementation for it.
    [u setClass:NSTableView.class forClassName:@"NSComboTableView"];
    [u setClass:MineNibRuntimeAttributes.class forClassName:@"NSIBUserDefinedRuntimeAttributesConnector"];
}
static NSURL *archiveURL(NSURL *url) {
    BOOL dir = NO;
    if (!url.fileURL || ![NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&dir])
        return nil;
    if (!dir)
        return url;
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    NSInteger target = version.majorVersion * 10000 + version.minorVersion * 100 + version.patchVersion;
    NSInteger best = 0;
    NSString *variant = nil;
    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:url.path error:NULL]) {
        NSString *stem = file.stringByDeletingPathExtension;
        if (![file.pathExtension isEqual:@"nib"] || ![stem hasPrefix:@"keyedobjects-"]) continue;
        const char *digits = [stem substringFromIndex:13].UTF8String;
        if (!*digits || strspn(digits, "0123456789") != strlen(digits)) continue;
        NSInteger minimum = strtol(digits, NULL, 10);
        if (minimum > best && minimum <= target) { variant = file; best = minimum; }
    }
    if (variant) return [url URLByAppendingPathComponent:variant];
    for (NSString *name in @[ @"keyedobjects.nib", @"objects.nib" ]) {
        NSURL *u = [url URLByAppendingPathComponent:name];
        if ([u checkResourceIsReachableAndReturnError:NULL])
            return u;
    }
    return nil;
}

static NSURL *storyboardNibURL(NSURL *directory, NSString *name) {
    if (![name isKindOfClass:NSString.class] || !name.length ||
        ![name isEqual:name.lastPathComponent] || [name isEqual:@"."] || [name isEqual:@".."])
        return nil;
    return [directory URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"nib"]];
}

@interface MineStoryboardSceneOwner : NSObject
@property(retain) id sceneController;
@end
@implementation MineStoryboardSceneOwner
- (void)dealloc {
    [_sceneController release];
    [super dealloc];
}
@end

@implementation NSNib {
    NSData *_data;
    NSBundle *_bundle;
    NSString *_stringsTable;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSData *data=field(coder,@"NSNibFileData");
    if(![data isKindOfClass:NSData.class])archiveError(@"Embedded nib has no archive data");
    if([field(coder,@"NSNibFileImageBlobs") count] || [field(coder,@"NSNibFileSoundBlobs") count])
        archiveError(@"External embedded nib resource blobs are not supported");
    NSBundle *bundle=objc_getAssociatedObject(coder,&nibBundleKey);
    return [self initWithNibData:data bundle:bundle];
}
- (instancetype)initWithNibData:(NSData *)d bundle:(NSBundle *)b {
    if (!d) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _data = [d copy];
        _bundle = [(b ?: [NSBundle mainBundle]) retain];
    }
    return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)u {
    NSBundle *bundle=nil;
    for(NSString *path=u.path;path.length>1;path=path.stringByDeletingLastPathComponent){
        if([@[@"app",@"bundle",@"framework"] containsObject:path.pathExtension]){bundle=[NSBundle bundleWithPath:path];break;}
    }
    return [self mineInitWithURL:u bundle:bundle];
}
- (instancetype)mineInitWithURL:(NSURL *)url bundle:(NSBundle *)bundle {
    NSData *data = [NSData dataWithContentsOfURL:archiveURL(url)];
    if (!data && url)
        fprintf(stderr, "mine: nib resource unreadable: %s\n", url.lastPathComponent.UTF8String);
    if ((self = [self initWithNibData:data bundle:bundle]))
        _stringsTable = [url.path.lastPathComponent.stringByDeletingPathExtension copy];
    return self;
}
- (instancetype)initWithNibNamed:(NSString *)name bundle:(NSBundle *)bundle {
    bundle = bundle ?: NSBundle.mainBundle;
    NSURL *url = [bundle URLForResource:name
                         withExtension:[name.pathExtension isEqual:@"nib"] ? nil : @"nib"];
    return [self mineInitWithURL:url bundle:bundle];
}
- (BOOL)instantiateWithOwner:(id)owner topLevelObjects:(NSArray **)objects {
    return [self mineInstantiateWithOwner:owner externalObjects:nil topLevelObjects:objects];
}
- (BOOL)mineInstantiateWithOwner:(id)owner externalObjects:(NSDictionary *)externalObjects
                  topLevelObjects:(NSArray **)objects {
    return [self mineInstantiateWithOwner:owner externalObjects:externalObjects
                               storyboard:nil directory:nil creator:nil topLevelObjects:objects];
}
- (BOOL)mineInstantiateWithOwner:(id)owner externalObjects:(NSDictionary *)externalObjects
                      storyboard:(NSStoryboard *)storyboard directory:(NSURL *)directory
                         creator:(NSStoryboardControllerCreator)creator topLevelObjects:(NSArray **)objects {
    if (objects)
        *objects = nil;
    @try {
        NSKeyedUnarchiver *u =
            [[[NSKeyedUnarchiver alloc] initForReadingFromData:_data error:NULL] autorelease];
        if (!u)
            return NO;
        objc_setAssociatedObject(u,&nibBundleKey,_bundle,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        u.requiresSecureCoding = NO;
        u.decodingFailurePolicy = NSDecodingFailurePolicyRaiseException;
        aliases(u);
        NSDictionary *top = u.mineTopRecord;
        id root = top[@"IB.objectdata"] ?: top[@"root"];
        NSUInteger index = [u mineReferenceIndex:root];
        NSDictionary *record = (root && index < u.mineRecords.count) ? u.mineRecords[index] : top;
        if (![record isKindOfClass:NSDictionary.class])
            return NO;
        id external = record[@"NSRoot"] ?: record[@"NSOwner"];
        if (owner && [u mineReferenceIndex:external] != NSNotFound &&
            [u mineReferenceIndex:external] != 0)
            [u mineSubstitute:owner atReference:external];
        NSArray *records = u.mineRecords;
        for (NSUInteger i = 1; i < records.count; i++) {
            if (owner && i == [u mineReferenceIndex:external])
                continue;
            id item = records[i];
            NSString *type = [u mineClassNameForRecord:item];
            if (externalObjects && [type isEqual:@"NSNibExternalObjectPlaceholder"]) {
                NSString *key = [u mineDecodeReference:item[@"NSExternalObjectPlaceholderIdentifier"]];
                id replacement = key ? externalObjects[key] : nil;
                [u mineSubstitute:replacement atReference:@{@"CF$UID": @(i)}];
                continue;
            }
            if ([type isEqual:@"NSLocalizableString"]) {
                NSString *key = [u mineDecodeReference:item[@"NSKey"]];
                NSString *text = [u mineDecodeReference:item[@"NSDev"]];
                if (!text) {
                    NSData *data = item[@"NS.bytes"];
                    if ([data isKindOfClass:NSData.class])
                        text = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
                }
                if (key.length && _stringsTable)
                    text = [_bundle localizedStringForKey:key value:text table:_stringsTable];
                if (![text isKindOfClass:NSString.class]) archiveError(@"Invalid localizable nib string");
                [u mineSubstitute:text atReference:@{@"CF$UID":@(i)}];
                continue;
            }
            if([type isEqual:@"NSWindowTemplate"]) {
                NSString *name=[u mineDecodeReference:item[@"NSWindowClass"]];
                if(name.length) {
                    Class windowClass=NSClassFromString(name),parent=windowClass;
                    while(parent && parent!=NSWindow.class)parent=class_getSuperclass(parent);
                    if(!parent)archiveError([NSString stringWithFormat:@"Unavailable nib window class %@",name]);
                    [u mineUseClass:windowClass atIndex:i plainInit:NO];
                }
                continue;
            }
            if ([type isEqual:@"NSCustomResource"]) {
                NSString *resourceType = [u mineDecodeReference:item[@"NSClassName"]];
                if ([resourceType isEqual:@"NSImage"]) {
                    NSString *name = [u mineDecodeReference:item[@"NSResourceName"]];
                    NSImage *image = [NSImage mineImageNamed:name inBundle:_bundle];
                    if (!image && _bundle!=NSBundle.mainBundle) image=[NSImage imageNamed:name];
                    if (!image) NSLog(@"Could not load the nib image %@ from %@",name,_bundle.bundlePath);
                    [u mineSubstitute:image atReference:@{@"CF$UID": @(i)}];
                }
                continue;
            }
            if (![type isEqual:@"NSClassSwapper"] && ![type isEqual:@"NSCustomObject"] &&
                ![type isEqual:@"NSCustomView"])
                continue;
            id name = [u mineDecodeReference:[item objectForKey:@"NSClassName"]];
            Class c = [name isKindOfClass:NSString.class] ? NSClassFromString(name) : Nil;
            if (!c) {
                id original = [u mineDecodeReference:[item objectForKey:@"NSOriginalClassName"]];
                if ([original isKindOfClass:NSString.class])
                    c = NSClassFromString(original);
            }
            if (!c && !name)
                c = [type isEqual:@"NSCustomView"] ? NSView.class : NSObject.class;
            if (!c)
                return NO;
            if (c == NSApplication.class) {
                [u mineSubstitute:NSApplication.sharedApplication atReference:@{@"CF$UID" : @(i)}];
                continue;
            }
            // Custom object placeholders name the class but carry no keyed
            // state for it. Its initializer may create the controller's view.
            BOOL plain = [type isEqual:@"NSCustomObject"] ||
                         [[item objectForKey:@"NSInitializeWithInit"] boolValue] ||
                         !class_getInstanceMethod(c, @selector(initWithCoder:));
            [u mineUseClass:c atIndex:i plainInit:plain];
        }
        if (storyboard) {
            NSUInteger connectionsIndex = [u mineReferenceIndex:record[@"NSConnections"]];
            id connections = connectionsIndex < records.count ? records[connectionsIndex] : nil;
            NSArray *references = [connections isKindOfClass:NSDictionary.class] ? connections[@"NS.objects"] : nil;
            NSUInteger ownerIndex = [u mineReferenceIndex:external];
            for (id reference in references) {
                NSUInteger connectionIndex = [u mineReferenceIndex:reference];
                if (connectionIndex >= records.count) continue;
                id connection = records[connectionIndex];
                if (![connection isKindOfClass:NSDictionary.class] ||
                    [u mineReferenceIndex:connection[@"NSSource"]] != ownerIndex ||
                    ![[u mineDecodeReference:connection[@"NSLabel"]] isEqual:@"sceneController"])
                    continue;
                id controllerReference = connection[@"NSDestination"];
                NSUInteger controllerIndex = [u mineReferenceIndex:controllerReference];
                if (!controllerIndex || controllerIndex >= records.count) return NO;
                if (creator) [u mineUseCreator:creator atIndex:controllerIndex];
                id controller = [u mineDecodeReference:controllerReference];
                if ([controller isKindOfClass:NSViewController.class]) {
                    NSDictionary *scene = records[controllerIndex];
                    NSString *name = [u mineDecodeReference:scene[@"NSNibName"]];
                    NSDictionary *objects = [u mineDecodeReference:scene[@"NSExternalObjectsTableForViewLoading"]];
                    [(NSViewController *)controller mineSetStoryboard:storyboard
                        viewNib:storyboardNibURL(directory, name) externalObjects:objects bundle:_bundle];
                } else if ([controller isKindOfClass:NSWindowController.class]) {
                    [(NSWindowController *)controller mineSetStoryboard:storyboard];
                }
                break;
            }
        }
        MineNibData *graph = nil;
        if (root) {
            id obj = [u mineDecodeReference:root];
            if (![obj isKindOfClass:MineNibData.class])
                return NO;
            graph = obj;
        } else
            graph = [[[MineNibData alloc] initWithCoder:u] autorelease];
        if (!graph.top && !graph.all && !graph.connections && !graph.visible)
            return NO;
        NSMutableArray *out = [NSMutableArray array];
        if (graph.top) {
            for (id item in graph.top)
                if (item != owner && item != NSApp)
                    [out addObject:item];
        } else
            for (NSUInteger i = 0; i < graph.all.count; i++) {
                id obj = graph.all[i], parent = i < graph.parents.count ? graph.parents[i] : nil;
                if (obj != owner && obj != NSApp &&
                    (!parent || parent == graph.owner || parent == [NSNull null]) &&
                    ![obj isKindOfClass:NSNibConnector.class])
                    [out addObject:obj];
            }
        // Legacy keyed NSCustomView placeholders store their children in the
        // opposite order from ordinary NSView records. Preserve that archive
        // distinction after replacing the placeholder with its requested class.
        // The compact NIBArchive format already supplies drawing order.
        if (_data.length < 10 || memcmp(_data.bytes, "NIBArchive", 10)) {
            for (NSUInteger i = 1; i < records.count; ++i) {
                id record = records[i];
                if (![[u mineClassNameForRecord:record] isEqual:@"NSCustomView"])
                    continue;
                NSView *view = [u mineDecodeReference:@{@"CF$UID": @(i)}];
                NSArray *children = view.subviews;
                if (children.count < 2)
                    continue;
                NSMutableArray *ordered = [NSMutableArray arrayWithCapacity:children.count];
                for (NSUInteger n = children.count; n; --n)
                    [ordered addObject:children[n - 1]];
                view.subviews = ordered;
            }
        }
        // Data sources encoded in the view's record may reference sibling
        // controllers. Restore them after the complete object graph exists,
        // before explicit outlet connections override these record defaults.
        for(NSUInteger i=1;i<records.count;++i){
            id record=records[i];
            if(![record isKindOfClass:NSDictionary.class] || !record[@"NSTableColumns"])continue;
            id table=[u mineDecodeReference:@{@"CF$UID":@(i)}];
            if(![table isKindOfClass:NSTableView.class])continue;
            if(record[@"NSDataSource"])[table setDataSource:tableCollaborator(u,record[@"NSDataSource"])];
            if(record[@"NSDelegate"])[table setDelegate:tableCollaborator(u,record[@"NSDelegate"])];
        }
        // Explicit nib outlet connections override the archived record defaults.
        // Complete both phases before awakening any object.
        for (id connection in graph.connections)
            [connection connect];
        // Install constraints after the view graph exists; decoding a constraint
        // can refer back to an owner whose initWithCoder: is still in progress.
        for(NSUInteger i=1;i<records.count;++i){
            id record=records[i];if(![record isKindOfClass:NSDictionary.class] || !record[@"NSViewConstraints"])continue;
            id view=[u mineDecodeReference:@{@"CF$UID":@(i)}];
            if(![view isKindOfClass:NSView.class])archiveError(@"Constraint owner is not a view");
            [view addConstraints:[u mineDecodeReference:record[@"NSViewConstraints"]]];
        }
        for (NSUInteger i = 1; i < records.count; ++i) {
            id record = records[i];
            if (![record isKindOfClass:NSDictionary.class] || !record[@"NSLayoutGuideSystemConstraints"]) continue;
            id guide = [u mineDecodeReference:@{@"CF$UID": @(i)}];
            if (![guide isKindOfClass:NSLayoutGuide.class]) archiveError(@"Invalid system layout guide in nib");
            [NSLayoutConstraint activateConstraints:[u mineDecodeReference:record[@"NSLayoutGuideSystemConstraints"]]];
        }
        [u finishDecoding];
        NSHashTable *awoken = [NSHashTable hashTableWithOptions:NSHashTableObjectPointerPersonality];
        for (id obj in [u mineDecodedObjects]) {
            if ([obj isKindOfClass:NSNibConnector.class] || obj == graph)
                continue;
            if (![awoken containsObject:obj]) {
                [awoken addObject:obj];
                [obj awakeFromNib];
            }
        }
        if (owner && ![awoken containsObject:owner])
            [owner awakeFromNib];
        for (NSWindow *w in graph.visible)
            if ([w isKindOfClass:NSWindow.class])
                [w orderFront:nil];
        if (objects)
            *objects = out;
        return YES;
    } @catch (NSException *e) {
        fprintf(stderr, "mine: nib %s could not be instantiated: %s: %s\n",
                (_stringsTable ?: @"embedded").UTF8String, e.name.UTF8String, e.reason.UTF8String);
        return NO;
    }
}
- (BOOL)instantiateNibWithOwner:(id)owner topLevelObjects:(NSArray **)objects {
    return [self instantiateWithOwner:owner topLevelObjects:objects];
}
- (BOOL)instantiateNibWithExternalNameTable:(NSDictionary *)names {
    NSArray *top = nil;
    BOOL ok = [self instantiateWithOwner:names[NSNibOwner] topLevelObjects:&top];
    NSMutableArray *collector = names[NSNibTopLevelObjects];
    if (ok && [collector isKindOfClass:NSMutableArray.class])
        [collector addObjectsFromArray:top];
    return ok;
}
- (void)dealloc {
    [_data release];
    [_bundle release];
    [_stringsTable release];
    [super dealloc];
}
@end

@implementation NSStoryboard {
    NSBundle *_bundle;
    NSURL *_directory;
    NSDictionary *_info;
}
+ (NSStoryboard *)mainStoryboard {
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *name = bundle.infoDictionary[@"NSMainStoryboardFile"];
    return name.length ? [self storyboardWithName:name bundle:bundle] : nil;
}
+ (instancetype)storyboardWithName:(NSStoryboardName)name bundle:(NSBundle *)bundle {
    bundle = bundle ?: NSBundle.mainBundle;
    NSURL *directory = [bundle URLForResource:name withExtension:@"storyboardc"];
    NSDictionary *info = directory ? [NSDictionary dictionaryWithContentsOfURL:
        [directory URLByAppendingPathComponent:@"Info.plist"]] : nil;
    if (![info[@"NSViewControllerIdentifiersToNibNames"] isKindOfClass:NSDictionary.class])
        mineRaise(NSInvalidArgumentException, [NSString stringWithFormat:@"Could not load storyboard %@", name]);
    NSStoryboard *storyboard = [[[self alloc] init] autorelease];
    storyboard->_bundle = [bundle retain];
    storyboard->_directory = [directory retain];
    storyboard->_info = [info retain];
    return storyboard;
}
- (id)instantiateInitialController {
    return [self instantiateInitialControllerWithCreator:nil];
}
- (id)instantiateInitialControllerWithCreator:(NSStoryboardControllerCreator)creator {
    NSString *identifier = _info[@"NSStoryboardDesignatedEntryPointIdentifier"];
    return identifier.length ? [self instantiateControllerWithIdentifier:identifier creator:creator] : nil;
}
- (id)instantiateControllerWithIdentifier:(NSStoryboardSceneIdentifier)identifier {
    return [self instantiateControllerWithIdentifier:identifier creator:nil];
}
- (id)instantiateControllerWithIdentifier:(NSStoryboardSceneIdentifier)identifier
                                  creator:(NSStoryboardControllerCreator)creator {
    NSString *name = _info[@"NSViewControllerIdentifiersToNibNames"][identifier];
    NSURL *url = storyboardNibURL(_directory, name);
    NSNib *nib = url ? [[[NSNib alloc] mineInitWithURL:url bundle:_bundle] autorelease] : nil;
    if (!nib)
        mineRaise(NSInvalidArgumentException, [NSString stringWithFormat:@"Unknown storyboard scene %@", identifier]);
    MineStoryboardSceneOwner *owner = [[[MineStoryboardSceneOwner alloc] init] autorelease];
    if (![nib mineInstantiateWithOwner:owner externalObjects:@{@"NSStoryboardPlaceholder": self}
                            storyboard:self directory:_directory creator:creator topLevelObjects:NULL] ||
        !owner.sceneController)
        mineRaise(NSInternalInconsistencyException, [NSString stringWithFormat:@"Could not load storyboard scene %@", identifier]);
    return owner.sceneController;
}
- (BOOL)mineLoadMainMenuForApplication:(NSApplication *)app topLevelObjects:(NSArray **)objects {
    NSString *identifier = _info[@"NSStoryboardMainMenu"];
    NSString *name = identifier ? _info[@"NSViewControllerIdentifiersToNibNames"][identifier] : nil;
    if (!name) return YES;
    NSURL *url = storyboardNibURL(_directory, name);
    NSNib *nib = url ? [[[NSNib alloc] mineInitWithURL:url bundle:_bundle] autorelease] : nil;
    return [nib mineInstantiateWithOwner:app externalObjects:@{@"NSStoryboardPlaceholder": self}
                         topLevelObjects:objects];
}
- (void)dealloc {
    [_bundle release];
    [_directory release];
    [_info release];
    [super dealloc];
}
@end
@implementation NSBundle (NSNibLoading)
+ (BOOL)loadNibNamed:(NSString *)name owner:(id)owner {
    return [[NSBundle bundleForClass:[owner class]] ?: [NSBundle mainBundle] loadNibNamed:name
                                                                                    owner:owner
                                                                          topLevelObjects:NULL];
}
+ (BOOL)loadNibFile:(NSString *)p externalNameTable:(NSDictionary *)names withZone:(NSZone *)zone {
    NSNib *nib = [[[NSNib alloc] initWithContentsOfURL:[NSURL fileURLWithPath:p]] autorelease];
    return [nib instantiateNibWithExternalNameTable:names];
}
- (BOOL)loadNibNamed:(NSString *)name owner:(id)owner topLevelObjects:(NSArray **)objects {
    return [[[[NSNib alloc] initWithNibNamed:name
                                      bundle:self] autorelease] instantiateWithOwner:owner
                                                                     topLevelObjects:objects];
}
@end
