import LocalAuthentication
import SwiftUI
import UIKit

/// Keeps others who hold the phone away from the pedal, if somebody switched that on. iOS asks for Face ID or Touch ID, and
/// for the phone's own passcode if that fails. This has nothing to do with the passcode of the Pi.
@MainActor
enum Lock {
    private static let kept = "lock"
    /// Somebody who only looked something up in another app is not asked again.
    nonisolated static let patience: TimeInterval = 5 * 60

    #if DEBUG
        /// A test says here what iOS would answer: `allow` or `refuse`. That also switches the lock on.
        private static let told = ProcessInfo.processInfo.environment["FIREWALKER_LOCK"]
    #endif

    static var isOn: Bool {
        #if DEBUG
            if told != nil { return true }
        #endif
        return UserDefaults.standard.bool(forKey: kept)
    }

    /// What iOS asks for here. `nil` on a phone without a passcode, as it could not ask for anything.
    static var name: String? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return nil }
        // Only known after that question.
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return "passcode" }
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "passcode"
        }
    }

    /// Whether it is the owner who holds the phone.
    static func ask(_ reason: String) async -> Bool {
        #if DEBUG
            if let told { return told == "allow" }
        #endif
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            // Without a passcode on the phone nobody could ever get in again, and whoever took it off had to know it.
            return (error as? LAError)?.code == .passcodeNotSet
        }
    }

    /// It takes the owner to switch it on and off.
    static func set(_ isOn: Bool) async -> Bool {
        guard await ask(isOn ? "Ask for this before the app opens." : "Stop asking before the app opens.") else { return false }
        UserDefaults.standard.set(isOn, forKey: kept)
        return true
    }

    nonisolated static func isDue(left: Date?, now: Date = .now) -> Bool {
        guard let left else { return true }
        let away = now.timeIntervalSince(left)
        return away > patience || away < 0 // somebody set the clock back
    }
}

/// Lies over everything else, questions and sheets too, until iOS says that it is the owner.
@MainActor
final class LockWindow {
    private var window: UIWindow?
    private var isAsking = false
    var isShown: Bool { window != nil }

    func show(in scene: UIWindowScene, onOpen: @escaping () -> Void) {
        guard window == nil else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = DarkController(rootView: LockView { [weak self] in self?.ask(onOpen) })
        window.makeKeyAndVisible()
        self.window = window
    }

    func ask(_ onOpen: @escaping () -> Void) {
        guard isShown, !isAsking else { return }
        isAsking = true
        Task {
            let isOwner = await Lock.ask("Open Firewalker, which controls your pedal.")
            isAsking = false
            guard isOwner else { return }
            window?.isHidden = true
            window?.windowScene = nil // it would go on deciding how the clock looks
            window = nil
            onOpen()
        }
    }
}

/// What others see of the app while it is in the background, if the lock is on.
struct CoverView: View {
    var body: some View {
        Brand().frame(maxWidth: .infinity, maxHeight: .infinity).page()
    }
}

struct LockView: View {
    let onUnlock: () -> Void

    var body: some View {
        Column(hasHalvesOnPhone: true, isCentered: true) {
            Brand()
            Text("Locked").font(.title3.weight(.semibold)).foregroundStyle(Look.muted)
        } content: {
            Button("Unlock", action: onUnlock).buttonStyle(BigButton(kind: .main))
        }
        .page()
    }
}

/// The switch for it. It only moves once iOS has asked.
struct LockSwitch: View {
    @State private var isOn = Lock.isOn
    @State private var isAsking = false

    var body: some View {
        if let name = Lock.name {
            Toggle("Ask for \(name)", isOn: Binding(get: { isOn }, set: { wanted in
                isAsking = true
                Task {
                    if await Lock.set(wanted) { isOn = wanted }
                    isAsking = false
                }
            }))
            .disabled(isAsking)
        } else {
            Text("To lock this app, set a passcode for this device first.")
        }
    }
}
