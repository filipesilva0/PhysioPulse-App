import SwiftUI
import UIKit

/// A patient's file on the iPhone: contacts, what to know before the session (front-desk note, red flags,
/// main complaint), plan, prescriptions and consents, latest test scores and notes. Write a progress note from
/// the toolbar. Reception gets the reduced file (no clinical parts), decided by the server.
/// Every open is written to the access log by the server.
struct PatientView: View {
    @Environment(AppModel.self) private var model
    let id: String
    let name: String

    @State private var file: PatientFile?
    @State private var recordings: [RecordingRow] = []
    @State private var error: String?
    @State private var compose: Compose?
    @State private var recordAsk = false
    @State private var mapsAsk = false

    /// What the note sheet opens with.
    struct Compose: Identifiable {
        var id = UUID()
        var draft: Note?
        var recordingId: String?
    }

    private var me: Me? { model.me }

    var body: some View {
        List {
            Group {
            if let f = file, f.isInstitution {
                // An institution (a school or care home that brings several children): contacts and its children.
                // Notes live on each child's own file.
                header(f)
                contact(f.patient, institution: true)
                children(f.members ?? [])
                if let n = f.patient.adminNote, !n.isEmpty { Section { labeled(L("Nota da receção", "Front-desk note"), n) } }
            } else if let f = file {
                header(f)
                contact(f.patient)
                if let i = f.institution {
                    Section {
                        NavigationLink(value: Route.patient(id: i.id, name: i.name)) {
                            LabeledContent(L("Instituição", "Institution"), value: i.name)
                        }
                    }
                }
                beforeYouStart(f)
                plan(f)
                if !f.prescriptions.isEmpty { prescriptions(f.prescriptions) }
                consents(f.consents)
                if f.isFull {
                    if !readyRecordings.isEmpty { recordingsSection }
                    tests(f)
                    notes(f)
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .overlay { LoadState(loading: file == nil, error: file == nil ? error : nil, empty: false, emptyTitle: "", emptyIcon: "", retry: load) }
        .pageBackground()
        .navigationTitle(file?.patient.name ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if me?.isClinical == true && file?.isFull == true && file?.isInstitution == false {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { compose = Compose() } label: { Label(L("Nota de evolução", "Progress Note"), systemImage: "square.and.pencil") }
                        if me?.canRecord == true {
                            Button { recordAsk = true } label: { Label(L("Gravar sessão…", "Record Session…"), systemImage: "mic") }
                                .disabled(model.recorder.isActive)
                        }
                    } label: {
                        Label(L("Novo", "New"), systemImage: "plus")
                    } primaryAction: {
                        compose = Compose()
                    }
                }
            }
        }
        .refreshable { await load() }
        .task { await load(); openDemo() }
        .reloadOnChange(load)
        .sheet(item: $compose) { c in
            NoteComposer(patientId: id, patientName: file?.patient.name ?? name, appointmentId: todaysAppointment, draft: c.draft, recordingId: c.recordingId)
        }
        .sheet(isPresented: $recordAsk) {
            StartRecordingSheet(patientId: id, patientName: file?.patient.name ?? name, appointmentId: todaysAppointment)
        }
    }

    /// Today's booked visit of this patient, if any (a note or recording made now belongs to it).
    private var todaysAppointment: String? {
        file?.appointments.first { Calendar.current.isDateInToday($0.start) && ($0.status == "booked" || $0.status == "done") }?.id
    }

    private var readyRecordings: [RecordingRow] { recordings.filter { $0.status == "ready" && $0.noteId == nil } }

    // ───────── sections ─────────

    private func header(_ f: PatientFile) -> some View {
        let p = f.patient
        let age = Fmt.age(p.birthDate)
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(p.name).font(.title2.bold())
                Text((f.isInstitution ? [L("Instituição", "Institution"), "N.º \(Fmt.number(p.number))"]
                      : ["N.º \(Fmt.number(p.number))", age.map { L("\($0) anos", "\($0) years") }, p.therapistName].compactMap { $0 }).joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    /// An institution's children, each opening their own file.
    private func children(_ list: [Member]) -> some View {
        Section(L("Crianças", "Children")) {
            if list.isEmpty {
                Text(L("Ainda sem crianças. Adicione-as no computador.", "No children yet. Add them on the computer.")).foregroundStyle(.secondary)
            }
            ForEach(list) { m in
                NavigationLink(value: Route.patient(id: m.id, name: m.name)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name)
                        Text([Fmt.age(m.birthDate).map { L("\($0) anos", "\($0) years") }, Dates.parse(m.nextAt).map { Fmt.when($0) }, m.billToInstitution ? nil : L("paga a família", "family pays")]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func contact(_ p: PatientRec, institution: Bool = false) -> some View {
        let tel = { (s: String) in URL(string: "tel:" + s.filter { $0.isNumber || $0 == "+" }) }
        Section(L("Contacto", "Contact")) {
            if let ph = p.phone, !ph.isEmpty, let u = tel(ph) {
                Link(destination: u) { LabeledContent(L("Telefone", "Phone"), value: ph) }
            }
            if let e = p.email, !e.isEmpty {
                LabeledContent(L("Email", "Email")) { Text(e).textSelection(.enabled) }
            }
            if let ad = p.address, !ad.isEmpty {
                Button { mapsAsk = true } label: {
                    LabeledContent(L("Morada", "Address")) { Text(ad).multilineTextAlignment(.trailing) }
                }
                .foregroundStyle(.primary)
                .confirmationDialog(L("Abrir a morada no Mapas?", "Open the address in Maps?"), isPresented: $mapsAsk, titleVisibility: .visible) {
                    Button(L("Abrir no Mapas", "Open in Maps")) {
                        var c = URLComponents(string: "maps://")!
                        c.queryItems = [URLQueryItem(name: "daddr", value: ad)]
                        if let u = c.url { UIApplication.shared.open(u) }
                    }
                    Button(L("Copiar morada", "Copy Address")) { UIPasteboard.general.string = ad }
                } message: {
                    Text(L("O Mapas da Apple recebe só a morada, não o nome.", "Apple Maps gets only the address, not the name."))
                }
            }
            if let g = p.guardianName, !g.isEmpty {
                if let gp = p.guardianPhone, !gp.isEmpty, let u = tel(gp) {
                    Link(destination: u) { LabeledContent(institution ? L("Pessoa de contacto", "Contact person") : L("Representante", "Guardian"), value: "\(g) · \(gp)") }
                } else {
                    LabeledContent(institution ? L("Pessoa de contacto", "Contact person") : L("Representante", "Guardian"), value: g)
                }
            }
            if (p.phone ?? "").isEmpty && (p.email ?? "").isEmpty && (p.address ?? "").isEmpty {
                Text(L("Sem contactos na ficha", "No contact details on file")).foregroundStyle(.secondary)
            }
        }
    }

    /// The things to know before seeing the patient: red flags first, the complaint, medication, the front-desk note.
    @ViewBuilder
    private func beforeYouStart(_ f: PatientFile) -> some View {
        let a = f.anamnesis
        let flags = a?.redFlags ?? []
        let note = f.patient.adminNote ?? ""
        if !flags.isEmpty || !(a?.mainComplaint ?? "").isEmpty || !note.isEmpty {
            Section(L("Antes de começar", "Before You Start")) {
                ForEach(flags, id: \.self) { fl in
                    Label(fl, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if let a {
                    if !a.mainComplaint.isEmpty { labeled(L("Queixa principal", "Main complaint"), a.mainComplaint) }
                    if !a.goals.isEmpty { labeled(L("Objetivos", "Goals"), a.goals) }
                    if !a.medication.isEmpty { labeled(L("Medicação", "Medication"), a.medication) }
                    if !a.medicalHistory.isEmpty { labeled(L("Antecedentes", "Medical history"), a.medicalHistory) }
                }
                if !note.isEmpty { labeled(L("Nota da receção", "Front-desk note"), note) }
            }
        }
    }

    private func labeled(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(text).textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    private func plan(_ f: PatientFile) -> some View {
        let now = Date()
        let upcoming = f.appointments.filter { $0.status == "booked" && $0.start > now }.sorted { $0.startsAt < $1.startsAt }.prefix(4)
        let last = f.appointments.filter { $0.status == "done" }.max { $0.startsAt < $1.startsAt }
        return Section(L("Plano", "Plan")) {
            ForEach(f.plans ?? []) { p in
                LabeledContent(p.name) {
                    if p.kind == "pack", let r = p.remaining { Text(L("restam \(r)", "\(r) left")).foregroundStyle(r <= 2 ? Color.orange : Color.secondary) }
                    else if let u = p.usedMonth { Text(L("\(u) este mês", "\(u) this month")) }
                }
            }
            ForEach(Array(upcoming)) { x in
                LabeledContent(Fmt.when(x.start), value: [Labels.kind(x.kind), x.therapistName].compactMap { $0 }.joined(separator: " · "))
            }
            if upcoming.isEmpty { Text(L("Nenhuma marcação futura", "No upcoming appointments")).foregroundStyle(.secondary) }
            if let last { LabeledContent(L("Última sessão", "Last session"), value: Fmt.shortDate(last.start)) }
        }
    }

    private func prescriptions(_ list: [Prescription]) -> some View {
        Section(L("Prescrições", "Prescriptions")) {
            ForEach(list) { x in
                LabeledContent {
                    Text(L("\(x.remaining) de \(x.sessionsTotal)", "\(x.remaining) of \(x.sessionsTotal)")).foregroundStyle(x.remaining <= 2 ? Color.orange : Color.secondary)
                } label: {
                    Text(x.doctor.isEmpty ? L("Prescrição", "Prescription") : x.doctor)
                    Text([x.specialty, Dates.parse(x.validUntil).map { L("válida até \(Fmt.shortDate($0))", "valid until \(Fmt.shortDate($0))") }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
        }
    }

    private func consents(_ list: [ConsentRow]) -> some View {
        Section(L("Consentimentos", "Consents")) {
            ForEach(list) { c in
                LabeledContent(Labels.consent(c.kind)) {
                    Text(Labels.consentState(c)).foregroundStyle(c.state == "valid" && c.granted ? Color.secondary : Color.orange)
                }
            }
            if list.isEmpty { Text(L("Nenhum assinado", "None signed")).foregroundStyle(.orange) }
        }
    }

    private var recordingsSection: some View {
        Section {
            ForEach(readyRecordings) { r in
                Button { compose = Compose(recordingId: r.id) } label: {
                    LabeledContent {
                        Text(Fmt.minutes(r.seconds ?? 0))
                    } label: {
                        Label(L("Rascunho da gravação", "Recording Draft"), systemImage: "waveform")
                        Text([Dates.parse(r.createdAt).map(Fmt.when), r.createdByName].compactMap { $0 }.joined(separator: " · "))
                    }
                }
            }
        } header: {
            Text(L("Gravações prontas", "Recordings Ready"))
        } footer: {
            Text(L("A IA da clínica fez um rascunho. Reveja-o e assine a nota.", "The clinic’s AI drafted a note. Check it and sign it."))
        }
    }

    @ViewBuilder
    private func tests(_ f: PatientFile) -> some View {
        let latest = Dictionary(grouping: f.tests ?? [], by: \.testCode).values
            .compactMap { group in group.max(by: { a, b in a.takenOn < b.takenOn }) }
            .sorted { a, b in a.testCode < b.testCode }
        if !latest.isEmpty {
            Section(L("Testes (último resultado)", "Tests (Latest Score)")) {
                ForEach(latest) { t in
                    LabeledContent {
                        Text("\(Fmt.num(t.score))\(t.maxScore.map { " / \(Fmt.num($0))" } ?? "")").monospacedDigit()
                    } label: {
                        Text(Labels.test(t.testCode))
                        Text(Dates.parse(t.takenOn).map(Fmt.shortDate) ?? "")
                    }
                }
            }
        }
    }

    private func notes(_ f: PatientFile) -> some View {
        let all = f.notes ?? []
        let drafts = all.filter { $0.signedAt == nil && ($0.createdBy == me?.id || me?.isOwner == true) }.sorted { $0.createdAt > $1.createdAt }
        let signed = all.filter { $0.signedAt != nil }.sorted { ($0.signedAt ?? "") > ($1.signedAt ?? "") }
        return Group {
            if !drafts.isEmpty {
                Section(L("Rascunhos", "Drafts")) {
                    ForEach(drafts) { n in
                        Button { compose = Compose(draft: n) } label: { noteRow(n, date: n.createdAt, who: n.createdByName) }
                            .foregroundStyle(.primary)
                    }
                }
            }
            Section(L("Notas assinadas", "Signed Notes")) {
                ForEach(signed.prefix(20)) { n in
                    NavigationLink(value: Route.note(n)) { noteRow(n, date: n.signedAt, who: n.signedByName) }
                }
                if signed.isEmpty { Text(L("Ainda não há notas assinadas", "No signed notes yet")).foregroundStyle(.secondary) }
            }
        }
    }

    private func noteRow(_ n: Note, date: String?, who: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text([Dates.parse(date).map(Fmt.date), who].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            Text(NoteView.preview(n)).lineLimit(3)
        }
    }

    // ───────── loading ─────────

    private func load() async {
        do {
            file = try await API.shared.get("/patients/\(id)")
            error = nil
            if me?.canRecord == true, file?.isFull == true {
                recordings = (try? await API.shared.get("/patients/\(id)/recordings", as: RecordingList.self).recordings) ?? []
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private struct RecordingList: Decodable { var recordings: [RecordingRow] }

    private func openDemo() {
        guard Demo.on, Demo.arg("-demoOpen") == "note", compose == nil else { return }
        compose = Compose(recordingId: "r1")
    }
}

/// A signed note, whole.
struct NoteView: View {
    let note: Note

    static func preview(_ n: Note) -> String {
        let s = n.text.trimmed
        if !s.isEmpty { return s }
        let b = n.blocks.map(\.summary).filter { !$0.isEmpty }.joined(separator: " · ")
        return b.isEmpty ? L("(sem texto)", "(no text)") : b
    }

    var body: some View {
        List {
            Group {
            Section {
                LabeledContent(L("Modelo", "Template"), value: NoteTemplates.name(note.template))
                if let s = Dates.parse(note.signedAt) { LabeledContent(L("Assinada", "Signed"), value: "\(Fmt.date(s)), \(Fmt.time(s))") }
                if let w = note.signedByName { LabeledContent(L("Por", "By"), value: w) }
            }
            let measures = note.blocks.filter { !$0.summary.isEmpty }
            if !measures.isEmpty {
                Section(L("Medidas", "Measures")) {
                    ForEach(measures) { b in Text(b.summary) }
                }
            }
            if !note.text.trimmed.isEmpty {
                Section(L("Nota", "Note")) { Text(note.text).textSelection(.enabled) }
            }
        }
        .listRowBackground(Theme.card)
        }
        .pageBackground()
        .navigationTitle(Dates.parse(note.signedAt).map(Fmt.date) ?? L("Nota", "Note"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
