import AppKit

/// A1: tells when nobody can see Smalti's card, a primary adapter that calls `AgentApprovals.screenLocked(_:)`: the
/// screen locks (`com.apple.screenIsLocked` / `…Unlocked`, distributed) or, review 2, the session goes to another
/// user (fast user switching posts no lock). Called on the main actor.
@MainActor
final class ScreenLockObserver {
    private let distributed = DistributedNotificationCenter.default()
    private let workspace = NSWorkspace.shared.notificationCenter
    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(onChange: @escaping @MainActor (Bool) -> Void) {
        let events: [(NotificationCenter, Notification.Name, Bool)] = [
            (distributed, Notification.Name("com.apple.screenIsLocked"), true),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), false),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, true),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, false),
        ]
        for (center, name, isLocked) in events {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onChange(isLocked) }
            }
            tokens.append((center, token))
        }
    }

    isolated deinit {
        tokens.forEach { $0.center.removeObserver($0.token) }
    }
}
