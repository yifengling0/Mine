// SPDX-License-Identifier: MIT -- Swift path operations use the shared C implementation.
@_exported import CoreGraphics

public enum CGPathFillRule: Int {
    case winding = 0
    case evenOdd = 1
}

extension CGColor {
    public static var black: CGColor { CGColorGetConstantColor(kCGColorBlack)!.takeUnretainedValue() }
    public static var clear: CGColor { CGColorGetConstantColor(kCGColorClear)!.takeUnretainedValue() }
    public static var white: CGColor { CGColorGetConstantColor(kCGColorWhite)!.takeUnretainedValue() }
}

extension CGContext {
    public func setLineDash(phase: CGFloat, lengths: [CGFloat]) {
        lengths.withUnsafeBufferPointer { CGContextSetLineDash(self, phase, $0.baseAddress, $0.count) }
    }
    public func fillPath(using rule: CGPathFillRule = .winding) {
        if rule == .evenOdd { CGContextEOFillPath(self) } else { CGContextFillPath(self) }
    }
    public func showGlyphs(_ glyphs: [CGGlyph], at positions: [CGPoint]) {
        precondition(glyphs.count == positions.count, "Each glyph requires a position")
        guard !glyphs.isEmpty else { return }
        glyphs.withUnsafeBufferPointer { glyphBuffer in
            positions.withUnsafeBufferPointer { positionBuffer in
                CGContextShowGlyphsAtPositions(self, glyphBuffer.baseAddress, positionBuffer.baseAddress,
                                               glyphBuffer.count)
            }
        }
    }
}

extension CGMutablePath {
    public func move(to point: CGPoint, transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathMoveToPoint(self, &transform, point.x, point.y)
    }
    public func addLine(to point: CGPoint, transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddLineToPoint(self, &transform, point.x, point.y)
    }
    public func addLines(between points: [CGPoint], transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        points.withUnsafeBufferPointer { CGPathAddLines(self, &transform, $0.baseAddress, $0.count) }
    }
    public func addEllipse(in rect: CGRect, transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddEllipseInRect(self, &transform, rect)
    }
    public func addPath(_ path: CGPath, transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddPath(self, &transform, path)
    }
    public func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint,
                         transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddCurveToPoint(self, &transform, control1.x, control1.y, control2.x, control2.y, end.x, end.y)
    }
    public func addQuadCurve(to end: CGPoint, control: CGPoint,
                             transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddQuadCurveToPoint(self, &transform, control.x, control.y, end.x, end.y)
    }
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat,
                       clockwise: Bool, transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddArc(self, &transform, center.x, center.y, radius, startAngle, endAngle, clockwise)
    }
    public func addRelativeArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, delta: CGFloat,
                               transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddRelativeArc(self, &transform, center.x, center.y, radius, startAngle, delta)
    }
    public func addArc(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat,
                       transform: CGAffineTransform = CGAffineTransformIdentity) {
        var transform = transform
        CGPathAddArcToPoint(self, &transform, tangent1End.x, tangent1End.y, tangent2End.x, tangent2End.y, radius)
    }
}

extension CGPath {
    public func copy(strokingWithWidth lineWidth: CGFloat, lineCap: CGLineCap, lineJoin: CGLineJoin,
                     miterLimit: CGFloat, transform: CGAffineTransform = CGAffineTransformIdentity) -> CGPath {
        var transform = transform
        return CGPathCreateCopyByStrokingPath(self, &transform, lineWidth, lineCap, lineJoin, miterLimit)!
    }

    public func contains(_ point: CGPoint, using rule: CGPathFillRule = .winding,
                         transform: CGAffineTransform = CGAffineTransformIdentity) -> Bool {
        var transform = transform
        return CGPathContainsPoint(self, &transform, point, rule == .evenOdd)
    }
}
