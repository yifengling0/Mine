// SPDX-License-Identifier: MIT
import CoreGraphics
@_exported import Foundation

public struct AffineTransform: ReferenceConvertible, Hashable, Codable, Sendable {
    public typealias ReferenceType = NSAffineTransform
    public var m11, m12, m21, m22, tX, tY: CGFloat

    public init(m11: CGFloat, m12: CGFloat, m21: CGFloat, m22: CGFloat, tX: CGFloat, tY: CGFloat) {
        (self.m11, self.m12, self.m21, self.m22, self.tX, self.tY) = (m11, m12, m21, m22, tX, tY)
    }

    private init(_ transform: CGAffineTransform) {
        self.init(m11: transform.a, m12: transform.b, m21: transform.c, m22: transform.d,
                  tX: transform.tx, tY: transform.ty)
    }

    private var matrix: CGAffineTransform { CGAffineTransformMake(m11, m12, m21, m22, tX, tY) }

    public static let identity = AffineTransform()

    public init() { self.init(CGAffineTransformIdentity) }
    public init(translationByX x: CGFloat, byY y: CGFloat) { self.init(CGAffineTransformMakeTranslation(x, y)) }
    public init(scaleByX x: CGFloat, byY y: CGFloat) { self.init(CGAffineTransformMakeScale(x, y)) }
    public init(scale factor: CGFloat) { self.init(scaleByX: factor, byY: factor) }
    public init(rotationByRadians angle: CGFloat) { self.init(CGAffineTransformMakeRotation(angle)) }
    public init(rotationByDegrees angle: CGFloat) { self.init(rotationByRadians: angle * (.pi / 180)) }

    public mutating func translate(x: CGFloat, y: CGFloat) { append(.init(translationByX: x, byY: y)) }
    public mutating func scale(x: CGFloat, y: CGFloat) { append(.init(scaleByX: x, byY: y)) }
    public mutating func scale(_ scale: CGFloat) { self.scale(x: scale, y: scale) }
    public mutating func rotate(byDegrees angle: CGFloat) { append(.init(rotationByDegrees: angle)) }
    public mutating func rotate(byRadians angle: CGFloat) { append(.init(rotationByRadians: angle)) }
    public mutating func append(_ transform: AffineTransform) {
        self = AffineTransform(CGAffineTransformConcat(matrix, transform.matrix))
    }
    public mutating func prepend(_ transform: AffineTransform) {
        self = AffineTransform(CGAffineTransformConcat(transform.matrix, matrix))
    }
    public func transform(_ point: CGPoint) -> CGPoint { CGPointApplyAffineTransform(point, matrix) }
    public func transform(_ size: CGSize) -> CGSize { CGSizeApplyAffineTransform(size, matrix) }

    public func inverted() -> AffineTransform? {
        let determinant = m11 * m22 - m12 * m21
        guard determinant.isFinite, determinant != 0 else { return nil }
        return AffineTransform(CGAffineTransformInvert(matrix))
    }

    public mutating func invert() {
        guard let inverse = inverted() else {
            preconditionFailure("Transform has no inverse")
        }
        self = inverse
    }

    public var description: String { "{m11:\(m11), m12:\(m12), m21:\(m21), m22:\(m22), tX:\(tX), tY:\(tY)}" }
    public var debugDescription: String { description }

    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        m11 = try values.decode(CGFloat.self)
        m12 = try values.decode(CGFloat.self)
        m21 = try values.decode(CGFloat.self)
        m22 = try values.decode(CGFloat.self)
        tX = try values.decode(CGFloat.self)
        tY = try values.decode(CGFloat.self)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        for value in [m11, m12, m21, m22, tX, tY] {
            try values.encode(value)
        }
    }

    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSAffineTransform {
        let reference = NSAffineTransform()!
        reference.transformStruct = NSAffineTransformStruct(m11: m11, m12: m12, m21: m21, m22: m22, tX: tX, tY: tY)
        return reference
    }

    public static func _getObjectiveCType() -> Any.Type { NSAffineTransform.self }

    public static func _forceBridgeFromObjectiveC(_ source: NSAffineTransform, result: inout Self?) {
        let values = source.transformStruct
        result = Self(m11: values.m11, m12: values.m12, m21: values.m21, m22: values.m22, tX: values.tX, tY: values.tY)
    }

    public static func _conditionallyBridgeFromObjectiveC(_ source: NSAffineTransform, result: inout Self?) -> Bool {
        _forceBridgeFromObjectiveC(source, result: &result)
        return true
    }

    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSAffineTransform?) -> Self {
        var value: Self?
        _forceBridgeFromObjectiveC(source!, result: &value)
        return value!
    }
}
