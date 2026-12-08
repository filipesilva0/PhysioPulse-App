import SwiftUI
import UIKit

/// One appointment: when, who, where (home visits), the front-desk note; then what you can do with it —
/// mark it done or missed (or put it back), open the patient's file, write the evolution note, record the session.
/// Group classes: tick who came.
struct AppointmentView: View {
    @Environment(AppModel.self) private var model
    @State var appointment: Appointment
    @State private var busy = false
    @State private var actionError: String?
    @State private var marked = 0
    @State private var failed = 0
    @State private var composing = false
    @State private var recordAsk = false
    @State private var mapsAsk = false

    private var a: Appointment { appointment }
    private var me: Me? { model.me }

    var body: some View {
        List {
            Group {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Fmt.longDay(a.start)).font(.headline)
                    Text("\(Fmt.time(a.start)) – \(Fmt.time(a.end))").font(.title3.monospacedDigit())
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                LabeledContent(L("Tipo", "Type"), value: Labels.kind(a.kind))
                if let t = a.therapistName { LabeledContent(L("Fisioterapeuta", "Therapist"), value: t) }
                LabeledContent(L("Estado", "Status"), value: statusText)
                if a.kind == "home", let ad = a.address, !ad.isEmpty {
                    Button { mapsAsk = true } label: {
                        LabeledContent(L("Morada", "Address")) { Text(ad).multilineTextAlignment(.trailing) }
                    }
                    .foregroundStyle(.primary)
                    .confirmationDialog(L("Abrir a morada no Mapas?", "Open the address in Maps?"), isPresented: $mapsAsk, titleVisibility: .visible) {
                        Button(L("Abrir no Mapas", "Open in Maps")) { openMaps(ad) }
                        Button(L("Copiar morada", "Copy Address")) { UIPasteboard.general.string = ad }
                    } message: {
                        Text(L("O Mapas da Apple recebe só a morada, não o nome nem a sessão.", "Apple Maps gets only the address, not the name or the session."))
                    }
                    if let m = a.travelMinutes, m > 0 { LabeledContent(L("Deslocação", "Travel"), value: "\(m) min") }
                }
                if let n = a.adminNote, !n.isEmpty {
                    LabeledContent(L("Nota", "Note")) { Text(n).multilineTextAlignment(.trailing).textSelection(.enabled) }
                }
            }

            if a.hasPatient {
                Section {
                    if a.status == "booked" && a.canClose {
                        Button { Task { await mark("done") } } label: { Label(L("Marcar como realizada", "Mark as Done"), systemImage: "checkmark.circle") }
                        Button { Task { await mark("no_show") } } label: { Label(L("Marcar falta", "Mark as No-Show"), systemImage: "person.fill.xmark") }
                    }
                    if a.status == "done" || a.status == "no_show" {
                        Button { Task { await mark("booked") } } label: { Label(L("Repor marcação", "Restore Appointment"), systemImage: "arrow.uturn.backward") }
                    }
                    if let pid = a.patientId {
                        NavigationLink(value: Route.patient(id: pid, name: a.patientName ?? "")) {
                            Label(L("Abrir ficha", "Open File"), systemImage: "folder")
                        }
                    }
                    if me?.isClinical == true {
                        Button { composing = true } label: { Label(L("Nota de evolução…", "Progress Note…"), systemImage: "square.and.pencil") }
                    }
                    // Also after its hour and once marked done: a session is often recorded (or dictated) afterwards (owner, 8 Dec 2026).
                    if me?.canRecord == true && (a.status == "booked" || a.status == "done") && (Calendar.current.isDateInToday(a.start) || a.start < Date()) {
                        Button { recordAsk = true } label: { Label(L("Gravar esta sessão…", "Record This Session…"), systemImage: "mic") }
                            .disabled(model.recorder.isActive)
                    }
                }
                .disabled(busy)
            }

            if a.kind == "class", let people = a.attendees, !people.isEmpty {
                Section(L("Inscritos", "Attendees")) {
                    ForEach(people, id: \.patientId) { p in
                        if a.canClose {
                            Toggle(p.name, isOn: Binding(get: { p.attended == true }, set: { v in Task { await attend(p, v) } }))
                        } else {
                            Text(p.name)
                        }
                    }
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .pageBackground()
        .navigationTitle(a.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: marked)
        .sensoryFeedback(.error, trigger: failed)
        .errorAlert($actionError)
        .sheet(isPresented: $composing) {
            if let pid = a.patientId {
                NoteComposer(patientId: pid, patientName: a.patientName ?? "", appointmentId: a.id)
            }
        }
        .sheet(isPresented: $recordAsk) {
            if let pid = a.patientId {
                StartRecordingSheet(patientId: pid, patientName: a.patientName ?? "", appointmentId: a.id)
            }
        }
        .reloadOnChange(reload)
    }

    private var statusText: String {
        if a.status == "booked" && a.start <= Date() && a.end > Date() { return L("A decorrer", "In progress") }
        if a.status == "booked" && a.end <= Date() && a.hasPatient { return L("Por fechar", "Not marked") }
        return Labels.status(a.status)
    }

    private func mark(_ status: String) async {
        busy = true; defer { busy = false }
        do {
            try await ApptActions.mark(a, status)
            appointment.status = status
            marked += 1
        } catch { actionError = error.localizedDescription; failed += 1 }
    }

    private func attend(_ p: Attendee, _ v: Bool) async {
        do {
            try await API.shared.call("PATCH", "/appointments/\(a.id)/attendees/\(p.patientId)", ["attended": v])
            if let i = appointment.attendees?.firstIndex(where: { $0.patientId == p.patientId }) { appointment.attendees?[i].attended = v }
            marked += 1
        } catch { actionError = error.localizedDescription; failed += 1 }
    }

    /// The appointment again after a change (the class ticks, the status from another screen).
    private func reload() async {
        guard !Demo.on else { return }
        let d0 = Dates.startOfDay(a.start)
        if let l = try? await API.shared.get("/appointments?from=\(q(Dates.iso(d0)))&to=\(q(Dates.iso(Dates.addDays(d0, 1))))", as: [Appointment].self),
           let x = l.first(where: { $0.id == a.id }) { appointment = x }
    }

    private func openMaps(_ address: String) {
        var c = URLComponents(string: "maps://")!
        c.queryItems = [URLQueryItem(name: "daddr", value: address)]
        if let u = c.url { UIApplication.shared.open(u) }
    }
}
