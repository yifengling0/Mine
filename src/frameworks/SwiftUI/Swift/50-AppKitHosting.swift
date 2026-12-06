// SPDX-License-Identifier: MIT
public import AppKit
public import CoreGraphics
public import Foundation

@available(macOS 13.0, *)
public struct NSHostingSizingOptions: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let minSize = Self(rawValue: 1 << 0)
    public static let intrinsicContentSize = Self(rawValue: 1 << 1)
    public static let maxSize = Self(rawValue: 1 << 2)
    public static let preferredContentSize = Self(rawValue: 1 << 3)
    public static let standardBounds: Self = [.minSize, .intrinsicContentSize, .maxSize]
}

@MainActor @preconcurrency
open class NSHostingView<Content: View>: NSView {
    private let hosted: MineViewHost<Content>
    private var sizeConstraints: [NSLayoutConstraint] = []

    public var sizingOptions: NSHostingSizingOptions = .standardBounds {
        didSet {
            if oldValue != sizingOptions { invalidateSizing() }
        }
    }

    open var rootView: Content {
        get { hosted.rootView }
        set {
            hosted.rootView = newValue
            invalidateSizing()
        }
    }

    public required init(rootView: Content) {
        hosted = MineViewHost(rootView: rootView)
        super.init(frame: .zero)
        installRoot()
    }

    public required init?(coder: NSCoder, rootView: Content) {
        hosted = MineViewHost(rootView: rootView)
        super.init(coder: coder)
        installRoot()
    }

    public required override init?(coder: NSCoder) { return nil }

    private func installRoot() {
        var environment = EnvironmentValues()
        configureMinePlatformEnvironment(&environment)
        hosted.environment = environment
        let root = hosted.nsView
        root.frame = bounds
        root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable
        addSubview(root)
        hosted.onLayoutInvalidated = { [weak self] in self?.invalidateSizing() }
        needsUpdateConstraints = true
    }

    private func invalidateSizing() {
        invalidateIntrinsicContentSize()
        needsUpdateConstraints = true
    }

    fileprivate func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        hosted.measure(proposal)
    }

    open override var intrinsicContentSize: CGSize {
        guard sizingOptions.contains(.intrinsicContentSize) else {
            return CGSize(width: NSViewNoIntrinsicMetric, height: NSViewNoIntrinsicMetric)
        }
        return fittingSize
    }

    open override var fittingSize: CGSize { hosted.layout() }

    private func constrainSize(_ size: CGSize, relation: NSLayoutRelation) {
        let dimensions = [(NSLayoutAttributeWidth, size.width), (NSLayoutAttributeHeight, size.height)]
        for (attribute, limit) in dimensions where limit.isFinite {
            if let constraint = NSLayoutConstraint(item: self, attribute: attribute, relatedBy: relation,
                    toItem: nil, attribute: NSLayoutAttributeNotAnAttribute, multiplier: 1, constant: limit) {
                addConstraint(constraint)
                sizeConstraints.append(constraint)
            }
        }
    }

    open override func updateConstraints() {
        for constraint in sizeConstraints { removeConstraint(constraint) }
        sizeConstraints.removeAll(keepingCapacity: true)
        if !_cocoaBoolValue(translatesAutoresizingMaskIntoConstraints) {
            if sizingOptions.contains(.minSize) {
                constrainSize(sizeThatFits(ProposedViewSize.zero), relation: NSLayoutRelationGreaterThanOrEqual)
            }
            if sizingOptions.contains(.maxSize) {
                constrainSize(sizeThatFits(.infinity), relation: NSLayoutRelationLessThanOrEqual)
            }
        }
        super.updateConstraints()
    }
}

@MainActor @preconcurrency
open class NSHostingController<Content: View>: NSViewController {
    private var content: Content

    public var sizingOptions: NSHostingSizingOptions = .standardBounds {
        didSet {
            if _cocoaBoolValue(isViewLoaded) {
                (view as? NSHostingView<Content>)?.sizingOptions = sizingOptions
            }
        }
    }

    open var rootView: Content {
        get { content }
        set {
            content = newValue
            if _cocoaBoolValue(isViewLoaded) { (view as? NSHostingView<Content>)?.rootView = newValue }
        }
    }

    public required init(rootView: Content) {
        content = rootView
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder, rootView: Content) {
        content = rootView
        super.init(coder: coder)
        installHostingView()
    }

    public required override init?(coder: NSCoder) { return nil }

    open override func loadView() {
        installHostingView()
    }

    private func installHostingView() {
        let hostingView = NSHostingView(rootView: content)
        hostingView.sizingOptions = sizingOptions
        view = hostingView
    }

    open override var preferredContentSize: CGSize {
        get {
            if sizingOptions.contains(.preferredContentSize),
               let hostingView = view as? NSHostingView<Content> {
                return hostingView.fittingSize
            }
            return super.preferredContentSize
        }
        set { super.preferredContentSize = newValue }
    }

    public func sizeThatFits(in size: CGSize) -> CGSize {
        (view as? NSHostingView<Content>)?.sizeThatFits(ProposedViewSize(size)) ?? .zero
    }
}
