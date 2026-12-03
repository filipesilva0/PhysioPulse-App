import SwiftUI

/// PhysioPulse for iPhone: what a physiotherapist needs while working in the clinic or on a home visit, away from
/// the computer — today's sessions, the schedule, patient files, evolution notes (with on-device dictation) and
/// session recording for the clinic's local AI. Everything else stays in the desktop app.
///
/// Native SwiftUI throughout (system tab bar, navigation stacks, sheets, lists), following the Apple HIG.
/// It talks to the same clinic server as the desktop app, with the same rules (claude/SECURITY.md › Phase 5).
@main
struct PhysioPulseApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var wasInBackground = false

    var body: some View {
        ZStack {
            switch model.gate {
            case .boot: Color(.systemGroupedBackground).ignoresSafeArea()
            case .signIn: SignInView()
            case .locked, .unlocking: LockView()
            case .open: MainTabs()
            }
            // The app switcher keeps a picture of the screen: hide patient data from it.
            if phase != .active && !Demo.on && model.gate == .open {
                PrivacyCover()
            }
        }
        .environment(\.locale, Prefs.shared.lang.locale)
        .task { model.start() }
        .onChange(of: phase) { _, p in
            switch p {
            case .background:
                wasInBackground = true
                model.lockIfNeeded()
            case .active:
                // Coming back from the home screen or another app asks for Face ID straight away. (Not after the
                // Face ID prompt itself, which only makes the app inactive for a moment.)
                if wasInBackground && model.gate == .locked { Task { await model.unlock() } }
                wasInBackground = false
            default: break
            }
        }
    }
}

/// What the app switcher shows while PhysioPulse isn't on screen.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            Image(systemName: "lock.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}
