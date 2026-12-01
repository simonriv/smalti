import Foundation

/// A1: tells when the screen locks and unlocks, through the distributed notifications macOS posts for it
/// (`com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`). Called on the main actor.
@MainActor
final class ScreenLockObserver {
    private let center = DistributedNotificationCenter.default()
    private var tokens: [NSObjectProtocol] = []

    init(onChange: @escaping @MainActor (Bool) -> Void) {
        for (name, isLocked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onChange(isLocked) }
            }
            tokens.append(token)
        }
    }

    isolated deinit {
        tokens.forEach(center.removeObserver)
    }
}
