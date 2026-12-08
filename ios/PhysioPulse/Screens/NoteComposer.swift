import SwiftUI

/// A progress note (nota de evolução) on the iPhone: the template's measures, the text (typed or dictated on the
/// iPhone itself), then Guardar (a draft the computer also sees) or Assinar (final: it can't change after, and the
/// server files it as PDF). Opened new, from a draft, or from a session recording's AI draft.
/// Owner decision 3 Dec 2026: notes can be written and signed on the iPhone (home visits without the computer).
struct NoteComposer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    let patientId: String
    let patientName: String
    let appointmentId: String?
    let recordingId: String?

    @State private var noteId: String?
    @State private var template: String
    @State private var blocks: [Block]
    @State private var text: String
    @State private var aiUsed = false
    @State private var linkedRecording: String?
    @State private var edited = false
    @State private var busy = false
    @State private var loadingDraft = false
    @State private var error: String?
    @State private var askSign = false
    @State private var askDiscard = false
    @State private var done = 0
    @State private var failed = 0
    @State private var dictation = Dictation()
    @State private var textBefore = ""

    init(patientId: String, patientName: String, appointmentId: String? = nil, draft: Note? = nil, recordingId: String? = nil) {
        self.patientId = patientId
        self.patientName = patientName
        self.appointmentId = draft?.appointmentId ?? appointmentId
        self.recordingId = recordingId
        _noteId = State(initialValue: draft?.id)
        _template = State(initialValue: draft?.template ?? "blank")
        _blocks = State(initialValue: draft?.blocks ?? [])
        _text = State(initialValue: draft?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    Picker(L("Modelo", "Template"), selection: $template) {
                        ForEach(NoteTemplates.all) { t in Text(t.name).tag(t.id) }
                    }
                    .disabled(noteId != nil)
                    .onChange(of: template) { _, t in
                        if noteId == nil && !loadingDraft { blocks = NoteTemplates.blocks(t); edited = true }
                    }
                } footer: {
                    if aiUsed { Label(L("Rascunho feito pela IA da clínica a partir da gravação. Reveja antes de assinar.", "Drafted by the clinic’s AI from the recording. Check it before signing."), systemImage: "waveform") }
                }

                if blocks.contains(where: { $0.type != "checklist" }) {
                    Section(L("Medidas", "Measures")) {
                        ForEach($blocks) { $b in
                            if b.type != "checklist" { BlockEditor(block: $b) }
                        }
                    }
                }
                ForEach($blocks) { $b in
                    if b.type == "checklist" {
                        Section(b.label) { ChecklistEditor(block: $b) }
                    }
                }

                Section {
                    TextField(L("O que fez, como respondeu, o plano", "What you did, how they responded, the plan"), text: $text, axis: .vertical)
                        .lineLimit(6...)
                    Button {
                        if dictation.listening { dictation.stop() } else { textBefore = text; Task { await dictation.start() } }
                    } label: {
                        Label(dictation.listening ? L("Parar o ditado", "Stop Dictation") : L("Ditar", "Dictate"),
                              systemImage: dictation.listening ? "stop.circle.fill" : "mic")
                    }
                    .disabled(model.recorder.isActive)
                } header: {
                    Text(L("Nota", "Note"))
                } footer: {
                    if let e = dictation.error { Text(e).foregroundStyle(.red) }
                    else if dictation.listening { Text(L("A ouvir… o ditado é feito no iPhone, nada sai do aparelho.", "Listening… dictation runs on the iPhone; nothing leaves it.")) }
                }

                Section {
                    Button(L("Assinar nota…", "Sign Note…")) { askSign = true }
                        .disabled(busy || isEmpty)
                } footer: {
                    Text(L("Depois de assinada, a nota não pode ser alterada e fica guardada em PDF na pasta do utente.",
                           "Once signed, the note can’t be changed, and it’s filed as a PDF in the patient’s folder."))
                }
            }
            .listRowBackground(Theme.card)
            }
            .pageBackground()
            .navigationTitle(patientName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancelar", "Cancel")) { if edited { askDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(L("Guardar", "Save")) { Task { await saveDraft() } }.disabled(isEmpty)
                    }
                }
            }
            .overlay { if loadingDraft { ProgressView() } }
            .interactiveDismissDisabled(edited || busy)
            .onChange(of: text) { _, _ in edited = true }
            .onChange(of: blocks) { _, _ in edited = true }
            .onChange(of: dictation.heard) { _, h in
                guard !h.isEmpty else { return }
                text = textBefore.isEmpty ? h : textBefore + (textBefore.hasSuffix("\n") || textBefore.hasSuffix(" ") ? "" : " ") + h
            }
            .onDisappear { dictation.stop() }
            .confirmationDialog(L("Assinar a nota?", "Sign the note?"), isPresented: $askSign, titleVisibility: .visible) {
                Button(L("Assinar", "Sign")) { Task { await sign() } }
            } message: {
                Text(L("Depois de assinada não pode ser alterada.", "Once signed it can’t be changed."))
            }
            .confirmationDialog(L("Descartar as alterações?", "Discard your changes?"), isPresented: $askDiscard, titleVisibility: .visible) {
                Button(L("Descartar", "Discard"), role: .destructive) { dismiss() }
                Button(L("Guardar rascunho", "Save Draft")) { Task { await saveDraft() } }
            }
            .errorAlert($error)
            .sensoryFeedback(.success, trigger: done)
            .sensoryFeedback(.error, trigger: failed)
            .task { await loadRecordingDraft() }
        }
    }

    private var isEmpty: Bool { text.trimmed.isEmpty && !blocks.contains { !$0.summary.isEmpty } }

    /// A recording's AI draft into the note: its template, the values it found, the report and the plan.
    private func loadRecordingDraft() async {
        guard let rid = recordingId, noteId == nil, linkedRecording == nil else { return }
        loadingDraft = true
        defer { loadingDraft = false }
        do {
            let d = try await API.shared.get("/recordings/\(rid)", as: RecordingDraft.self)
            let t = d.template.flatMap { id in NoteTemplates.all.first { $0.id == id }?.id } ?? template
            template = t
            var b = NoteTemplates.blocks(t)
            for i in b.indices {
                if let v = d.values?[b[i].key.camelCased] ?? d.values?[b[i].key] { b[i].apply(v) }
            }
            blocks = b
            text = [d.report, d.plan].compactMap { $0?.trimmed }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            aiUsed = true
            linkedRecording = rid
            edited = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    private func save() async throws -> String {
        var body: [String: Any] = ["template": template, "blocks": blocks.map(\.json), "text": text, "ai_assisted": aiUsed]
        if let r = linkedRecording { body["recording_id"] = r }
        if let id = noteId {
            try await API.shared.call("PATCH", "/notes/\(id)", body)
            return id
        }
        body["appointment_id"] = appointmentId ?? NSNull()
        struct Created: Decodable { var id: String }
        let c = try await API.shared.send("POST", "/patients/\(patientId)/notes", body, as: Created.self)
        noteId = c.id
        return c.id
    }

    private func saveDraft() async {
        dictation.stop()
        busy = true; defer { busy = false }
        do { try await save(); done += 1; edited = false; dismiss() } catch { self.error = error.localizedDescription; failed += 1 }
    }

    private func sign() async {
        dictation.stop()
        busy = true; defer { busy = false }
        do {
            let id = try await save()
            try await API.shared.call("POST", "/notes/\(id)/sign")
            done += 1
            edited = false
            dismiss()
        } catch {
            self.error = error.localizedDescription
            failed += 1
        }
    }
}

/// A scale (slider that follows the finger, "—" until measured), a choice, or a short text.
struct BlockEditor: View {
    @Binding var block: Block

    var body: some View {
        switch block.type {
        case "slider":
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(block.label)
                    Spacer()
                    Text(block.number.map { "\(Fmt.num($0))\(block.unit ?? "")" } ?? "—").monospacedDigit().foregroundStyle(block.number == nil ? .secondary : .primary)
                }
                HStack(spacing: 12) {
                    Slider(value: Binding(get: { block.number ?? block.min }, set: { block.number = $0 }),
                           in: block.min...max(block.max, block.min + 1), step: block.step ?? 1)
                        .tint(block.number == nil ? .gray : .accentColor)
                        .accessibilityLabel(block.label)
                    if block.number != nil {
                        Button { block.number = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L("Não medido", "Not Measured"))
                    }
                }
            }
            .padding(.vertical, 4)
        case "choice":
            Picker(block.label, selection: $block.choice) {
                Text(verbatim: "—").tag("")
                ForEach(block.options, id: \.self) { Text($0).tag($0) }
            }
        default:
            TextField(block.label, text: $block.text, axis: .vertical)
        }
    }
}

/// A checklist: tap a row to tick it.
struct ChecklistEditor: View {
    @Binding var block: Block

    var body: some View {
        ForEach(block.options, id: \.self) { o in
            let on = block.checked.contains(o)
            Button {
                if on { block.checked.removeAll { $0 == o } } else { block.checked.append(o) }
            } label: {
                HStack {
                    Text(o).foregroundStyle(.primary)
                    Spacer()
                    if on { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
            }
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}
