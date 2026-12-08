import SwiftUI

/// Before recording: which note template the AI should fill, and the question to ask the patient first.
struct StartRecordingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let patientId: String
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
                    Text(L("A gravação vai só para o servidor da clínica. A IA da clínica faz o rascunho da nota; a gravação é apagada quando a nota é assinada (ou ao fim de 30 dias).",
                           "The recording goes only to the clinic server. The clinic’s AI drafts the note; the recording is deleted when the note is signed (or after 30 days)."))
                }
                Section {
                    Button {
                        Task { await start() }
                    } label: {
                        Label(L("Começar a gravar", "Start Recording"), systemImage: "record.circle")
                    }
                    .disabled(busy)
                } header: {
                    Text(L("\(patientName.split(separator: " ").first.map(String.init) ?? patientName) aceitou ser gravado?", "Did \(patientName.split(separator: " ").first.map(String.init) ?? patientName) agree to be recorded?"))
                        .textCase(nil)
                }
            }
            .listRowBackground(Theme.card)
            }
            .pageBackground()
            .navigationTitle(L("Gravar sessão", "Record Session"))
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
