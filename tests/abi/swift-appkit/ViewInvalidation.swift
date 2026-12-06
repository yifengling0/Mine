// SPDX-License-Identifier: MIT
import AppKit
import Foundation

let specialKeys: [NSEvent.SpecialKey: Unicode.Scalar] = [
    .tab: "\u{9}", .rightArrow: "\u{f703}", .deleteForward: "\u{f728}", .f35: "\u{f726}"
]
for (key, scalar) in specialKeys {
    precondition(key.unicodeScalar == scalar && NSEvent.SpecialKey(rawValue: Int(scalar.value)) == key)
}

final class InvalidationProbeView: NSView {
    struct Count: NSViewInvalidating {
        func invalidate(view: NSView) {
            (view as! InvalidationProbeView).invalidations += 1
        }
    }

    var invalidations = 0
    @NSView.Invalidating(.display, .layout) var ellipsis = false
    @NSView.Invalidating(.constraints, .intrinsicContentSize, Count()) var padding = 0
    @NSView.Invalidating(Count(), Count(), Count(), Count(), Count(),
                         Count(), Count(), Count(), Count(), Count()) var maximum = 0
}

let view = InvalidationProbeView(frame: NSMakeRect(0, 0, 30, 20))!
view.needsDisplay = false
view.needsUpdateConstraints = false
view.needsLayout = false
view.ellipsis = false
precondition(!view.needsDisplay && !view.needsLayout, "An unchanged value dirtied the view")
view.ellipsis = true
precondition(view.ellipsis && view.needsDisplay && view.needsLayout, "A changed value must dirty display and layout")
view.padding = 3
view.padding = 3
precondition(view.padding == 3 && view.invalidations == 1 && view.needsUpdateConstraints,
             "Constraints and custom invalidation must run once")
view.maximum = 1
view.maximum = 1
precondition(view.maximum == 1 && view.invalidations == 11, "Each tuple member must invalidate once")
print("Swift AppKit view invalidation passed")

let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 5, pixelsHigh: 1, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: "NSDeviceRGBColorSpace", bytesPerRow: 20, bitsPerPixel: 32
)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.setCurrent(context)
NSColor(white: 1, alpha: 1)?.set()
let left = NSMakeRect(0, 0, 1, 1)
let right = NSMakeRect(4, 0, 1, 1)
[left, right].clip()
let border = NSMakeRect(0, 0, 5, 1)
[border].fill()
context.flushGraphics()
precondition(bitmap.bitmapData[3] == 255 && bitmap.bitmapData[11] == 0 &&
             bitmap.bitmapData[19] == 255, "A rectangle list must clip to the union")
NSGraphicsContext.saveGraphicsState()
context.compositingOperation = 0
[left].fill()
NSGraphicsContext.restoreGraphicsState()
context.flushGraphics()
precondition(bitmap.bitmapData[3] == 0 && bitmap.bitmapData[19] == 255 &&
             context.compositingOperation == 2, "Current compositing operation must be honored and restored")
NSGraphicsContext.setCurrent(nil)
print("Swift AppKit rectangle drawing passed")

final class LoadingController: NSViewController {
    @NSViewController.ViewLoading var loadedValue: Int
    var loads = 0

    override func loadView() {
        loads += 1
        loadedValue = 37
        view = NSView(frame: NSMakeRect(0, 0, 10, 10))
    }
}

let controller = LoadingController(nibName: nil, bundle: nil)!
precondition(controller.loads == 0)
precondition(controller.loadedValue == 37 && controller.loads == 1)
controller.loadedValue = 73
precondition(controller.loadedValue == 73 && controller.loads == 1)

if #available(macOS 12, *) {
    struct ArchivedAttribute<Key: CodableAttributedStringKey>: Codable {
        let value: Key.Value
        init(_ value: Key.Value) { self.value = value }
        init(from decoder: any Decoder) throws {
            value = try Key.decode(from: decoder)
        }
        func encode(to encoder: any Encoder) throws {
            try Key.encode(value, to: encoder)
        }
    }

    let color = NSColor(red: 0.75, green: 0.25, blue: 0.5, alpha: 1)
    let font = NSFont.boldSystemFont(ofSize: 19)!
    let paragraph = NSMutableParagraphStyle()!
    paragraph.firstLineHeadIndent = 9
    paragraph.lineSpacing = 4
    var text = AttributedString("Styled")
    text.appKit.font = font
    text.appKit.paragraphStyle = paragraph
    text.appKit.foregroundColor = color
    text.appKit.backgroundColor = color
    precondition(text.appKit.foregroundColor === color && text.appKit.backgroundColor === color)
    precondition(text.appKit.font === font && text.appKit.paragraphStyle === paragraph)
    typealias Scope = AttributeScopes.AppKitAttributes
    let archive = try JSONEncoder().encode(ArchivedAttribute<Scope.ForegroundColorAttribute>(color))
    let decoded = try JSONDecoder().decode(ArchivedAttribute<Scope.ForegroundColorAttribute>.self, from: archive).value
    precondition(decoded.redComponent == color.redComponent && decoded.greenComponent == color.greenComponent)

    let fontArchive = try JSONEncoder().encode(ArchivedAttribute<Scope.FontAttribute>(font))
    let restoredFont = try JSONDecoder().decode(ArchivedAttribute<Scope.FontAttribute>.self, from: fontArchive).value
    precondition(restoredFont.pointSize == 19 && restoredFont.fontName == font.fontName)
    let paragraphArchive = try JSONEncoder().encode(ArchivedAttribute<Scope.ParagraphStyleAttribute>(paragraph))
    let restoredParagraph = try JSONDecoder().decode(ArchivedAttribute<Scope.ParagraphStyleAttribute>.self, from: paragraphArchive).value
    precondition(restoredParagraph.firstLineHeadIndent == 9 && restoredParagraph.lineSpacing == 4)
}
print("Swift AppKit font, paragraph and color attributes and lazy controller passed")
