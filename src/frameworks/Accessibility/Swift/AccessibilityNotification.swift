// SPDX-License-Identifier: MIT
import AppKit
import Foundation

public protocol _AccessibilityNotifications {
    associatedtype _Info
    func post()
}

public enum AccessibilityNotification {
    public struct Announcement: _AccessibilityNotifications {
        public typealias _Info = NSAttributedString
        fileprivate let text: NSAttributedString

        public init(_ announcement: AttributedString) { self.init(NSAttributedString(announcement)) }
        public init(_ announcement: String) { self.init(NSAttributedString(string: announcement)!) }
        public init(_ announcement: NSAttributedString) {
            text = NSAttributedString(attributedString: announcement)!
        }
    }

    public struct LayoutChanged: _AccessibilityNotifications {
        public typealias _Info = Any?
        fileprivate let element: Any?

        public init(_ element: Any? = nil) { self.element = element }
    }

    public struct ScreenChanged: _AccessibilityNotifications {
        public typealias _Info = Any?
        fileprivate let element: Any?

        public init(_ element: Any? = nil) { self.element = element }
    }

    public struct PageScrolled: _AccessibilityNotifications {
        public typealias _Info = NSAttributedString
        fileprivate let text: NSAttributedString

        public init(_ announcement: AttributedString) { self.init(NSAttributedString(announcement)) }
        public init(_ announcement: String) { self.init(NSAttributedString(string: announcement)!) }
        public init(_ announcement: NSAttributedString) {
            text = NSAttributedString(attributedString: announcement)!
        }
    }
}

extension _AccessibilityNotifications {
    public func post() {
        guard let application = NSApp else { return }
        switch self {
        case let announcement as AccessibilityNotification.Announcement:
            postAnnouncement(announcement.text, on: application)
        case let change as AccessibilityNotification.LayoutChanged:
            NSAccessibilityPostNotification(change.element ?? application, NSNotification.Name.NSAccessibilityLayoutChanged.rawValue)
        case let change as AccessibilityNotification.ScreenChanged:
            NSAccessibilityPostNotification(change.element ?? application, NSNotification.Name.NSAccessibilityFocusedUIElementChanged.rawValue)
        case let scroll as AccessibilityNotification.PageScrolled:
            postAnnouncement(scroll.text, on: application)
        default:
            break
        }
    }
}

private func postAnnouncement(_ text: NSAttributedString, on application: NSApplication) {
    guard text.length > 0 else { return }
    let payload = [NSAccessibilityAnnouncementKey: text.string]._bridgeToObjectiveC()
    NSAccessibilityPostNotificationWithUserInfo(application, NSNotification.Name.NSAccessibilityAnnouncementRequested.rawValue, payload)
}
