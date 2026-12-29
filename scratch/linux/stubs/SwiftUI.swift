@_exported import Foundation
public final class ObservableObjectPublisher { public init() {}; public func send() {} }
public protocol ObservableObject: AnyObject {}
extension ObservableObject { public var objectWillChange: ObservableObjectPublisher { ObservableObjectPublisher() } }
@propertyWrapper public struct Published<T> { public var wrappedValue: T; public init(wrappedValue: T) { self.wrappedValue = wrappedValue }; public init(initialValue: T) { wrappedValue = initialValue } }
public final class NSWorkspace { public static let shared = NSWorkspace(); public let notificationCenter = NotificationCenter(); public static let didMountNotification = Notification.Name("m"), didUnmountNotification = Notification.Name("u") }
public struct Occ: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let visible = Occ(rawValue: 1) }
public final class NSWindow { public var canBecomeKey: Bool { true }; public var isVisible = false, occlusionState: Occ = [] }
@MainActor public final class NSApplication { public static let shared = NSApplication(); public nonisolated static let didBecomeActiveNotification = Notification.Name("a"); public var windows: [NSWindow] = [] }
@MainActor public let NSApp = NSApplication.shared
