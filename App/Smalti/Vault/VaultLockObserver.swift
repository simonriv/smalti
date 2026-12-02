import AppKit

/// F11: the vault closes when the Mac goes to sleep (`NSWorkspace.willSleepNotification`); a locked screen comes
/// from `ScreenLockObserver`. Called on the main actor.
@MainActor
final class VaultLockObserver {
    private let center = NSWorkspace.shared.notificationCenter
    private var token: NSObjectProtocol?

    init(onSleep: @escaping @MainActor () -> Void) {
        token = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onSleep() }
        }
    }

    isolated deinit {
        if let token { center.removeObserver(token) }
    }
}
