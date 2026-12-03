import SwiftUI

/// Where a row can lead, inside each tab's navigation stack.
enum Route: Hashable {
    case appointment(Appointment)
    case patient(id: String, name: String)
    case note(Note)
}

/// The system tab bar: Hoje, Agenda, Utentes, Definições. Each tab has its own navigation stack.
struct MainTabs: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            TodayView()
                .tabItem { Label(L("Hoje", "Today"), systemImage: "sun.max") }
                .tag(AppModel.Tab.today)
            ScheduleView()
                .tabItem { Label(L("Agenda", "Schedule"), systemImage: "calendar") }
                .tag(AppModel.Tab.schedule)
            PatientsView()
                .tabItem { Label(L("Utentes", "Patients"), systemImage: "person.2") }
                .tag(AppModel.Tab.patients)
            SettingsView()
                .tabItem { Label(L("Definições", "Settings"), systemImage: "gearshape") }
                .tag(AppModel.Tab.settings)
        }
        .sheet(isPresented: Binding(get: { model.recorder.isActive || model.recorder.state == .error }, set: { _ in })) {
            RecordingSheet()
        }
        // Haptics when a recording really starts, and when it reached the server.
        .sensoryFeedback(trigger: model.recorder.state) { old, new in old == .starting && new == .recording ? SensoryFeedback.start : nil }
        .sensoryFeedback(.success, trigger: model.recorder.sentSeconds)
        .alert(L("Gravação enviada", "Recording Sent"), isPresented: Binding(get: { model.recorder.sentSeconds != nil }, set: { if !$0 { model.recorder.sentSeconds = nil } })) {
            Button(L("OK", "OK")) {}
        } message: {
            Text(L("\(Fmt.minutes(model.recorder.sentSeconds ?? 0)). O rascunho da nota aparece na ficha do utente quando a IA da clínica terminar.",
                   "\(Fmt.minutes(model.recorder.sentSeconds ?? 0)). The note draft appears in the patient’s file when the clinic’s AI is done."))
        }
        .onAppear {
            if Demo.on, let t = Demo.arg("-demoTab") {
                let tabs: [String: AppModel.Tab] = ["schedule": .schedule, "patients": .patients, "settings": .settings]
                model.tab = tabs[t] ?? .today
            }
        }
    }
}

/// The destinations every stack can show.
struct RouteDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: Route.self) { r in
            switch r {
            case .appointment(let a): AppointmentView(appointment: a)
            case .patient(let id, let name): PatientView(id: id, name: name)
            case .note(let n): NoteView(note: n)
            }
        }
    }
}

extension View {
    func routes() -> some View { modifier(RouteDestinations()) }

    /// Reload when anything is written through the API (mark done, a new note…), like `useApi` on the desktop.
    func reloadOnChange(_ f: @escaping () async -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .physioChanged)) { _ in Task { await f() } }
    }

    /// An error as a system alert.
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert(L("Não foi possível", "Couldn’t Do That"), isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button(L("OK", "OK"), role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

/// One appointment in a list: time, who, what (and with whom), and its state once marked.
struct AppointmentRow: View {
    let a: Appointment
    var showTherapist = true

    var body: some View {
        let past = a.end < Date()
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.time(a.start)).font(.body.monospacedDigit())
                Text(Fmt.time(a.end)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(minWidth: 48, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.displayTitle).font(.body).foregroundStyle(a.kind == "block" ? .secondary : .primary)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            if a.status == "done" {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityLabel(Labels.status(a.status))
            } else if a.status == "no_show" {
                Image(systemName: "person.fill.xmark").foregroundStyle(.orange).accessibilityLabel(Labels.status(a.status))
            }
        }
        .opacity(a.status == "done" || (past && a.status == "booked" && a.kind == "block") ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [Labels.kind(a.kind)]
        if showTherapist, let t = a.therapistName, a.kind != "block" { parts.append(t) }
        if a.kind == "class" { parts.append("\(a.attendees?.count ?? 0)/\(a.capacity.map(String.init) ?? "—")") }
        if a.kind == "home", let ad = a.address, !ad.isEmpty { parts.append(ad) }
        return parts.joined(separator: " · ")
    }
}

/// Marking an appointment done, missed, or back to booked (same call as the desktop).
enum ApptActions {
    static func mark(_ a: Appointment, _ status: String) async throws {
        try await API.shared.call("PATCH", "/appointments/\(a.id)", ["status": status, "scope": "one"])
    }
}

/// Swipe actions on an appointment row: Realizada (leading) and Falta (trailing), or Repor once marked.
struct ApptSwipes: ViewModifier {
    let a: Appointment
    let act: (String) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if a.hasPatient {
            content
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    if a.status == "booked" && a.canClose {
                        Button { act("done") } label: { Label(L("Realizada", "Done"), systemImage: "checkmark") }.tint(.accentColor)
                    } else if a.status == "done" || a.status == "no_show" {
                        Button { act("booked") } label: { Label(L("Repor", "Restore"), systemImage: "arrow.uturn.backward") }.tint(.gray)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if a.status == "booked" && a.canClose {
                        Button { act("no_show") } label: { Label(L("Faltou", "No-Show"), systemImage: "person.fill.xmark") }.tint(.orange)
                    }
                }
        } else {
            content
        }
    }
}

/// Loading, failed, or nothing to show — the system's empty-state view.
struct LoadState: View {
    let loading: Bool
    let error: String?
    let empty: Bool
    let emptyTitle: String
    let emptyIcon: String
    var retry: (() async -> Void)?

    var body: some View {
        if let error {
            ContentUnavailableView {
                Label(L("Sem ligação ao servidor", "Can’t Reach the Server"), systemImage: "wifi.exclamationmark")
            } description: { Text(error) } actions: {
                if let retry { Button(L("Tentar de novo", "Try Again")) { Task { await retry() } } }
            }
        } else if loading {
            ProgressView()
        } else if empty {
            ContentUnavailableView(emptyTitle, systemImage: emptyIcon)
        }
    }
}
