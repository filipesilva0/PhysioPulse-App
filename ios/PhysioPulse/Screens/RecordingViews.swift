import SwiftUI

/// Before recording: which note template the AI should fill, and the question to ask the patient first.
struct StartRecordingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    /// nil: quick record, linked to the patient afterwards (Hoje › Por associar).
    let patientId: String?
    let patientName: String
    let appointmentId: String?

    @State private var template = "blank"
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    Picker(L("Modelo da nota", "Note template"), selection: $template) {
                        ForEach(NoteTemplates.all) { t in Text(t.name).tag(t.id) }
                    }
                } footer: {
                    Text((patientId == nil ? L("Escolhe o utente depois, em Hoje › Por associar. ", "You choose the patient afterwards, in Today › To Link. ") : "")
                         + L("Continua a gravar com o ecrã bloqueado. A gravação vai só para o servidor da clínica. A IA da clínica faz o rascunho da nota; a gravação é apagada quando a nota é assinada (ou ao fim de 30 dias).",
                             "It keeps recording with the screen locked. The recording goes only to the clinic server. The clinic’s AI drafts the note; the recording is deleted when the note is signed (or after 30 days)."))
                }
                Section {
                    Button {
                        Task { await start() }
                    } label: {
                        Label(L("Começar a gravar", "Start Recording"), systemImage: "record.circle")
                    }
                    .disabled(busy)
                } header: {
                    Group {
                        if patientId == nil {
                            Text(L("O utente aceitou ser gravado?", "Did the patient agree to be recorded?"))
                        } else {
                            Text(L("\(patientName.split(separator: " ").first.map(String.init) ?? patientName) aceitou ser gravado?", "Did \(patientName.split(separator: " ").first.map(String.init) ?? patientName) agree to be recorded?"))
                        }
                    }
                    .textCase(nil)
                }
            }
            .listRowBackground(Theme.card)
            }
            .pageBackground()
            .navigationTitle(patientId == nil ? L("Gravação rápida", "Quick Recording") : L("Gravar sessão", "Record Session"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancelar", "Cancel")) { dismiss() } }
            }
            .errorAlert($error)
        }
    }

    private func start() async {
        busy = true; defer { busy = false }
        do {
            try await model.recorder.start(patientId: patientId, name: patientName, template: template, appointmentId: appointmentId)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// While recording: time, level, pause, stop and send, delete. Stays open until it ends (it keeps recording with
/// the screen locked).
struct RecordingSheet: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var askDelete = false

    private var r: Recorder { model.recorder }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                if r.state == .error {
                    ContentUnavailableView(L("A gravação parou", "Recording Stopped"), systemImage: "mic.slash",
                                           description: Text(r.error ?? L("O que chegou ao servidor fica nas gravações do utente.", "What reached the server stays in the patient’s recordings.")))
                } else {
                    Text(Fmt.clock(r.seconds))
                        .font(.system(size: 64, weight: .light).monospacedDigit())
                        .accessibilityLabel(L("Duração \(Fmt.minutes(r.seconds))", "Length \(Fmt.minutes(r.seconds))"))
                    ProgressView(value: Double(r.level))
                        .tint(r.state == .recording ? .red : .gray)
                        .frame(maxWidth: 220)
                        .accessibilityHidden(true)
                    Text(stateText).foregroundStyle(.secondary)
                    if r.offline { Label(L("Sem ligação. Continua a gravar e envia quando voltar.", "Offline. Still recording; it sends when the connection is back."), systemImage: "wifi.slash").font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center) }
                }
                Spacer()
                controls
            }
            .padding(24)
            .pageBackground()
            .navigationTitle(r.patientName)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(r.isActive)
            .errorAlert($error)
            .confirmationDialog(L("Apagar esta gravação?", "Delete this recording?"), isPresented: $askDelete, titleVisibility: .visible) {
                Button(L("Apagar gravação", "Delete Recording"), role: .destructive) { Task { await r.discard() } }
            } message: {
                Text(L("O que foi gravado é apagado e não é transcrito.", "What was recorded is deleted and isn’t transcribed."))
            }
        }
    }

    private var stateText: String {
        switch r.state {
        case .starting: return L("A preparar o microfone…", "Getting the microphone ready…")
        case .finishing: return L("A enviar o resto…", "Sending the rest…")
        case .paused: return r.stopped ? L("Por enviar", "Not sent yet") : L("Em pausa", "Paused")
        default: return L("A gravar", "Recording")
        }
    }

    @ViewBuilder
    private var controls: some View {
        if r.state == .error {
            Button(L("Fechar", "Close")) { r.clearError() }
                .buttonStyle(PillButtonStyle())
        } else {
            VStack(spacing: 12) {
                Button {
                    Task { await stop() }
                } label: {
                    Label(r.stopped ? L("Enviar de novo", "Send Again") : L("Terminar e enviar", "Stop and Send"), systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle())
                .disabled(r.state == .finishing || r.state == .starting)
                HStack(spacing: 12) {
                    Button(role: .destructive) { askDelete = true } label: {
                        Label(L("Apagar…", "Delete…"), systemImage: "trash").frame(maxWidth: .infinity)
                    }
                    if !r.stopped {
                        Button {
                            if r.state == .recording { r.pause() } else { r.resume() }
                        } label: {
                            Label(r.state == .paused ? L("Continuar", "Resume") : L("Pausa", "Pause"),
                                  systemImage: r.state == .paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
                        }
                    }
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                .disabled(r.state == .finishing || r.state == .starting)
            }
        }
    }

    private func stop() async {
        do {
            _ = try await r.finish()
        } catch {
            if r.state != .error {
                self.error = L("Não foi possível enviar o fim da gravação. Verifique a ligação e toque em Enviar de novo.", "Couldn’t send the end of the recording. Check the connection and tap Send Again.")
            }
        }
    }
}

/// Link a quick recording to its patient and, if there is one today, that patient's session (owner, 8 Dec 2026:
/// "a quick record button to later link to a patient"). Once linked, its draft waits in the patient's file.
struct LinkRecordingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let recording: RecordingRow
    /// Today's appointments (to offer the session it belongs to).
    let today: [Appointment]
    var done: () -> Void

    @State private var query = ""
    @State private var list: [PatientRow] = []
    @State private var chosen: PatientRow?
    @State private var appointmentId: String?
    @State private var busy = false
    @State private var error: String?

    private var sessions: [Appointment] {
        guard let p = chosen else { return [] }
        return today.filter { $0.patientId == p.id || ($0.attendees ?? []).contains { $0.patientId == p.id } }
    }

    private var recordedLabel: String {
        let when: String = Fmt.when(Dates.parse(recording.createdAt) ?? Date())
        let length: String = Fmt.minutes(recording.seconds ?? 0)
        return L("Gravação de " + when + ", " + length, "Recorded " + when + ", " + length)
    }

    private func sessionLabel(_ a: Appointment) -> String {
        let start: Date = Dates.parse(a.startsAt) ?? Date()
        let time: String = Fmt.time(start)
        let kind: String = Labels.kind(a.kind)
        return time + " · " + kind
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                if let p = chosen {
                    Section(L("Utente", "Patient")) {
                        LabeledContent(p.name) { Button(L("Mudar", "Change")) { chosen = nil; appointmentId = nil } }
                    }
                    if !sessions.isEmpty {
                        Section(L("Sessão de hoje", "Today’s Session")) {
                            Picker(L("Sessão", "Session"), selection: $appointmentId) {
                                Text(L("Nenhuma", "None")).tag(String?.none)
                                ForEach(sessions) { a in Text(sessionLabel(a)).tag(Optional(a.id)) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                    }
                    Section {
                        Button { Task { await link() } } label: { Label(L("Associar a \(p.name)", "Link to \(p.name)"), systemImage: "link") }
                            .disabled(busy)
                    }
                } else {
                    Section {
                        ForEach(list) { p in
                            Button {
                                chosen = p
                                appointmentId = today.first { $0.patientId == p.id && $0.status != "cancelled" }?.id
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(p.name).foregroundStyle(.primary)
                                    Text("N.º \(Fmt.number(p.number))").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text(recordedLabel).textCase(nil)
                    }
                }
                }
                .listRowBackground(Theme.card)
            }
            .pageBackground()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Procurar utente", "Search Patients"))
            .task(id: query) { await load() }
            .navigationTitle(L("Associar gravação", "Link Recording"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancelar", "Cancel")) { dismiss() } } }
            .errorAlert($error)
        }
    }

    private func load() async {
        if !query.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
        let t = query.trimmed
        list = (try? await API.shared.get("/patients?limit=100" + (t.isEmpty ? "" : "&q=\(q(t))"))) ?? list
    }

    private func link() async {
        guard let p = chosen else { return }
        busy = true; defer { busy = false }
        var body: [String: Any] = ["patient_id": p.id]
        body["appointment_id"] = appointmentId ?? NSNull()
        do {
            try await API.shared.call("POST", "/recordings/\(recording.id)/link", body)
            done()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
