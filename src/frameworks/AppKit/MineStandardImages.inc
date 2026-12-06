/* SPDX-License-Identifier: MIT -- AppKit standard symbols drawn through the normal image painter. */
NSString *const NSImageNameStatusAvailable = @"NSStatusAvailable";
NSString *const NSImageNameStatusNone = @"NSStatusNone";
NSString *const NSImageNameStatusPartiallyAvailable = @"NSStatusPartiallyAvailable";
NSString *const NSImageNameStatusUnavailable = @"NSStatusUnavailable";

static void iconTriangle(NSBezierPath *path, NSPoint a, NSPoint b, NSPoint c) {
    [path moveToPoint:a]; [path lineToPoint:b]; [path lineToPoint:c]; [path closePath];
}

static NSImage *additionalStandardSymbol(NSString *name) {
    enum { Caution, Left, Right, Info, Documents, Folder, Reveal, Smart, VolumeHigh, VolumeLow,
           VolumeMedium, Forward, FavoriteOff, FavoriteOn, GetInfo, Pause, Play, Rewind,
           Add, Remove, Locked, Unlocked, Available, NoStatus, Partial, Unavailable };
    NSArray *names = @[NSImageNameCaution, NSImageNameGoLeftTemplate, NSImageNameGoRightTemplate,
        NSImageNameInfo, NSImageNameMultipleDocuments, NSImageNameFolder, NSImageNameRevealFreestandingTemplate,
        NSImageNameSmartBadgeTemplate, NSImageNameTouchBarAudioOutputVolumeHighTemplate,
        NSImageNameTouchBarAudioOutputVolumeLowTemplate, NSImageNameTouchBarAudioOutputVolumeMediumTemplate,
        NSImageNameTouchBarFastForwardTemplate, NSImageNameTouchBarFavoriteOffTemplate,
        NSImageNameTouchBarFavoriteOnTemplate, NSImageNameTouchBarGetInfoTemplate,
        NSImageNameTouchBarPauseTemplate, NSImageNameTouchBarPlayTemplate, NSImageNameTouchBarRewindTemplate,
        NSImageNameAddTemplate, NSImageNameRemoveTemplate, NSImageNameLockLockedTemplate, NSImageNameLockUnlockedTemplate,
        NSImageNameStatusAvailable, NSImageNameStatusNone, NSImageNameStatusPartiallyAvailable, NSImageNameStatusUnavailable];
    NSUInteger symbol = [names indexOfObject:name];
    if (symbol == NSNotFound) return nil;
    NSImage *image = [NSImage imageWithSize:NSMakeSize(16,16) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.blackColor set];
        NSBezierPath *path = [NSBezierPath bezierPath];
        path.lineWidth = 1.5;
        path.lineJoinStyle = NSRoundLineJoinStyle;
        path.lineCapStyle = NSRoundLineCapStyle;
        switch (symbol) {
            case Caution:
                [[NSColor colorWithCalibratedRed:1 green:.78 blue:.19 alpha:1] setFill];
                iconTriangle(path,NSMakePoint(1,2.3),NSMakePoint(15,2.3),NSMakePoint(8,14.4));
                [path fill]; [path stroke];
                [NSColor.blackColor setFill];
                NSRectFill(NSMakeRect(7.2,6.2,1.6,4.2));
                NSRectFill(NSMakeRect(7.2,3.9,1.6,1.6));
                break;
            case Info: case GetInfo:
                if (symbol == Info) [[NSColor colorWithCalibratedRed:.20 green:.46 blue:.78 alpha:1] set];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(1.5,1.5,13,13)] stroke];
                NSRectFill(NSMakeRect(7.2,4,1.6,5.2));
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(7.1,10.2,1.8,1.8)] fill];
                break;
            case Left: case Right: {
                CGFloat tip = symbol == Left ? 3 : 13, base = 16 - tip;
                [path moveToPoint:NSMakePoint(8,4)]; [path lineToPoint:NSMakePoint(tip,8)];
                [path lineToPoint:NSMakePoint(8,12)];
                [path moveToPoint:NSMakePoint(tip,8)]; [path lineToPoint:NSMakePoint(base,8)];
                [path stroke];
                break;
            }
            case Documents:
                [[NSColor colorWithCalibratedWhite:.36 alpha:1] setStroke];
                [path moveToPoint:NSMakePoint(5,13)]; [path lineToPoint:NSMakePoint(5,14.5)];
                [path lineToPoint:NSMakePoint(14,14.5)]; [path lineToPoint:NSMakePoint(14,5)];
                [path lineToPoint:NSMakePoint(12.5,5)];
                [path appendBezierPathWithRoundedRect:NSMakeRect(2,1.5,9,11) xRadius:.7 yRadius:.7];
                [path stroke];
                [NSColor.lightGrayColor setFill];
                NSRectFill(NSMakeRect(4,7.5,5,1)); NSRectFill(NSMakeRect(4,5,5,1));
                break;
            case Folder: case Reveal:
                [path moveToPoint:NSMakePoint(2,12)]; [path lineToPoint:NSMakePoint(6,12)];
                [path lineToPoint:NSMakePoint(8,10)]; [path lineToPoint:NSMakePoint(14,10)];
                [path lineToPoint:NSMakePoint(14,4)]; [path lineToPoint:NSMakePoint(2,4)];
                [path closePath]; [path stroke];
                if (symbol == Folder) break;
                [NSColor.blackColor setFill];
                [path removeAllPoints];
                iconTriangle(path,NSMakePoint(6.5,5.5),NSMakePoint(10,7),NSMakePoint(6.5,8.5));
                [path fill];
                break;
            case Smart: case FavoriteOff: case FavoriteOn:
                for (NSUInteger i=0; i<10; ++i) {
                    constexpr CGFloat pi = 3.14159265358979323846;
                    CGFloat angle = pi/2 + pi*i/5, radius = i%2 ? 2.75 : 6.7;
                    NSPoint point = NSMakePoint(8+cos(angle)*radius,7.7+sin(angle)*radius);
                    if (i) [path lineToPoint:point]; else [path moveToPoint:point];
                }
                [path closePath];
                if (symbol == FavoriteOn) [path fill]; else [path stroke];
                if (symbol == Smart) [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.5,6.2,3,3)] fill];
                break;
            case VolumeHigh: case VolumeLow: case VolumeMedium: {
                [path moveToPoint:NSMakePoint(1.5,6)]; [path lineToPoint:NSMakePoint(4.2,6)];
                [path lineToPoint:NSMakePoint(7.5,3.2)]; [path lineToPoint:NSMakePoint(7.5,12.8)];
                [path lineToPoint:NSMakePoint(4.2,10)]; [path lineToPoint:NSMakePoint(1.5,10)];
                [path closePath]; [path fill];
                [path removeAllPoints];
                NSUInteger count = symbol == VolumeHigh ? 3 : symbol == VolumeMedium ? 2 : 1;
                for (NSUInteger i=0; i<count; ++i) {
                    CGFloat r = 2.3 + 2.3*i;
                    [path moveToPoint:NSMakePoint(8.1+r*cos(-.72),8+r*sin(-.72))];
                    [path appendBezierPathWithArcWithCenter:NSMakePoint(8.1,8) radius:r
                                                startAngle:-41.25296 endAngle:41.25296];
                }
                [path stroke];
                break;
            }
            case Play:
                iconTriangle(path,NSMakePoint(4.4,2.3),NSMakePoint(13.5,8),NSMakePoint(4.4,13.7)); [path fill];
                break;
            case Pause:
                NSRectFill(NSMakeRect(4,3,2.7,10)); NSRectFill(NSMakeRect(9.3,3,2.7,10));
                break;
            case Forward: case Rewind: {
                CGFloat a = symbol == Forward ? 2 : 14, b = 8;
                CGFloat offset = symbol == Forward ? 6 : -6;
                for (NSUInteger i=0; i<2; ++i) {
                    iconTriangle(path,NSMakePoint(a,3.5),NSMakePoint(b,8),NSMakePoint(a,12.5));
                    a += offset; b += offset;
                }
                [path fill];
                break;
            }
            case Add: case Remove:
                NSRectFill(NSMakeRect(3, 7.25, 10, 1.5));
                if (symbol == Add) NSRectFill(NSMakeRect(7.25, 3, 1.5, 10));
                break;
            case Locked: case Unlocked: {
                BOOL open = symbol == Unlocked;
                [path moveToPoint:NSMakePoint(open ? 8 : 5, open ? 9.5 : 8)];
                if (!open) [path lineToPoint:NSMakePoint(5, 11.5)];
                [path curveToPoint:NSMakePoint(11, 11.5)
                    controlPoint1:NSMakePoint(open ? 8 : 5, 15.5) controlPoint2:NSMakePoint(11, 15.5)];
                [path lineToPoint:NSMakePoint(11, 8)];
                [path stroke];
                NSBezierPath *body = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(3, 2, 10, 6) xRadius:1 yRadius:1];
                body.lineWidth = 1.5;
                [body stroke];
                NSRectFill(NSMakeRect(7.25, 4, 1.5, 2));
                break;
            }
            case Available: case NoStatus: case Partial: case Unavailable: {
                NSArray<NSColor *> *colors = @[NSColor.systemGreenColor, NSColor.systemGrayColor,
                    NSColor.systemOrangeColor, NSColor.systemRedColor];
                [colors[symbol - Available] setFill];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(3, 3, 10, 10)] fill];
                break;
            }
        }
        return YES;
    }];
    [image setTemplate:[name hasSuffix:@"Template"]];
    return image;
}
