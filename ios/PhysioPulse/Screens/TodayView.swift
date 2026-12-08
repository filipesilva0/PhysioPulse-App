import SwiftUI

/// Hoje: your sessions today, in time order. Swipe right to mark one done, left for a no-show; tap to open it.
/// Therapists see their own day first and the rest of the team below; the owner also sees new devices waiting
/// for approval (they can approve them from here).
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var list: [Appointment]?
    @State private var devices: [PendingDevice] = []
    @State private var error: String?
    @State private var actionError: String?
    @State private var marked = 0
    @State private var failed = 0
    @State private var device: PendingDevice?
    @State private var unlinked: [RecordingRow] = []
    @State private var linking: RecordingRow?
    @State private var quickRecord = false

    private var me: Me? { model.me }
    private var today: [Appointment] { (list ?? []).filter { $0.kind != "block" && $0.status != "cancelled" }.sorted { $0.startsAt < $1.startsAt } }
    private var mine: [Appointment] { me?.role == "reception" ? today : today.filter { $0.therapistId == me?.id } }
    private var others: [Appointment] { me?.role == "reception" ? [] : today.filter { $0.therapistId != me?.id } }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Group {
                if list != nil {
                    Section {
                        Text(summary).foregroundStyle(.secondary)
                    }
                }
                if !devices.isEmpty {
                    Section(L("Para aprovar", "To Approve")) {
                        ForEach(devices) { d in
                            Button { device = d } label: {
                                LabeledContent {
                                    Text(d.code).font(.body.monospaced())
                                } label: {
                                    Text(d.name)
                                    Text(d.requestedByName ?? "—")
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
                if !unlinked.isEmpty {
                    Section {
                        ForEach(unlinked) { r in
                            Button { linking = r } label: {
                                LabeledContent {
                                    Text(r.status == "ready" ? L("Associar…", "Link…") : r.status == "failed" ? L("Falhou", "Failed") : L("A preparar", "Preparing"))
                                } label: {
                                    Label {
                                        Text(Fmt.when(Dates.parse(r.createdAt) ?? Date()))
                                        Text(Fmt.minutes(r.seconds ?? 0))
                                    } icon: { Image(systemName: "waveform") }
                                }
                            }
                            .foregroundStyle(.primary)
                            .swipeActions {
                                Button(role: .destructive) { Task { await deleteRecording(r) } } label: { Label(L("Apagar", "Delete"), systemImage: "trash") }
                            }
                        }
                    } header: {
                        Text(L("Gravações por associar", "Recordings to Link"))
                    } footer: {
                        Text(L("Escolha o utente de cada gravação. O rascunho da nota fica depois na ficha dele.", "Choose each recording’s patient. Its note draft then waits in their file."))
                    }
                }
                if !mine.isEmpty {
                    Section(me?.role == "reception" ? L("Sessões de hoje", "Today’s Sessions") : L("As minhas sessões", "My Sessions")) {
                        ForEach(mine) { a in row(a) }
                    }
                }
                if !others.isEmpty {
                    Section(L("Restante equipa", "Rest of the Team")) {
                        ForEach(others) { a in row(a) }
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .overlay { LoadState(loading: list == nil, error: list == nil ? error : nil, empty: list != nil && today.isEmpty && devices.isEmpty && unlinked.isEmpty,
                                 emptyTitle: L("Nada marcado para hoje", "Nothing Booked Today"), emptyIcon: "calendar", retry: load) }
            .pageBackground()
            .navigationTitle(L("Hoje", "Today"))
            .routes()
            .refreshable { await load() }
            .task { await load(); openDemo() }
            .toolbar {
                // Quick record: start now, choose the patient later (owner, 8 Dec 2026).
                if me?.canRecord == true {
                    ToolbarItem(placement: .primaryAction) {
                        Button { quickRecord = true } label: { Label(L("Gravação rápida", "Quick Recording"), systemImage: "mic") }
                            .disabled(model.recorder.isActive)
                    }
                }
            }
            .sheet(isPresented: $quickRecord) { StartRecordingSheet(patientId: nil, patientName: "", appointmentId: nil) }
            .sheet(item: $linking) { r in LinkRecordingSheet(recording: r, today: today) { Task { await load(); marked += 1 } } }
            .reloadOnChange(load)
            .sensoryFeedback(.success, trigger: marked)
            .sensoryFeedback(.error, trigger: failed)
            .errorAlert($actionError)
            .confirmationDialog(device.map { L("Aprovar \($0.name)?", "Approve \($0.name)?") } ?? "", isPresented: Binding(get: { device != nil }, set: { if !$0 { device = nil } }),
                                titleVisibility: .visible, presenting: device) { d in
                Button(L("Aprovar", "Approve")) { Task { await decide(d, "approve") } }
                Button(L("Recusar", "Decline"), role: .destructive) { Task { await decide(d, "revoke") } }
            } message: { d in
                Text(L("Confirme que o dispositivo mostra o código \(d.code). Pedido por \(d.requestedByName ?? "—").",
                       "Check the device shows the code \(d.code). Asked by \(d.requestedByName ?? "—")."))
            }
        }
    }

    private func row(_ a: Appointment) -> some View {
        NavigationLink(value: Route.appointment(a)) {
            AppointmentRow(a: a, showTherapist: me?.role != "therapist" || a.therapistId != me?.id)
        }
        .modifier(ApptSwipes(a: a) { s in Task { await mark(a, s) } })
    }

    private var summary: String {
        let day = Fmt.longDay(Date())
        let n = mine.filter { $0.kind != "class" }.count
        let done = mine.filter { $0.status == "done" }.count
        if n == 0 { return day }
        return "\(day) · " + L("\(done) de \(n) feitas", "\(done) of \(n) done")
    }

    private func load() async {
        let d0 = Dates.startOfDay(Date())
        do {
            list = try await API.shared.get("/appointments?from=\(q(Dates.iso(d0)))&to=\(q(Dates.iso(Dates.addDays(d0, 1))))")
            error = nil
            if me?.isOwner == true { devices = (try? await API.shared.get("/alerts", as: Alerts.self).devices) ?? [] }
            if me?.canRecord == true {
                struct Unlinked: Decodable { var recordings: [RecordingRow] }
                unlinked = (try? await API.shared.get("/recordings/unlinked", as: Unlinked.self).recordings) ?? unlinked
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func mark(_ a: Appointment, _ status: String) async {
        do { try await ApptActions.mark(a, status); marked += 1 } catch { actionError = error.localizedDescription; failed += 1 }
    }

    private func deleteRecording(_ r: RecordingRow) async {
        do { try await API.shared.call("DELETE", "/recordings/\(r.id)"); unlinked.removeAll { $0.id == r.id } } catch { actionError = error.localizedDescription; failed += 1 }
    }

    private func decide(_ d: PendingDevice, _ what: String) async {
        do { try await API.shared.call("POST", "/devices/\(d.id)/\(what)"); marked += 1 } catch { actionError = error.localizedDescription; failed += 1 }
        device = nil
    }

    private func openDemo() {
        guard Demo.on, model.tab == .today, path.isEmpty, let o = Demo.arg("-demoOpen"), let l = list else { return }
        if o == "appointment", let a = l.first(where: { $0.kind == "home" }) { path.append(Route.appointment(a)) }
    }
}

/// A value for a query string.
func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
