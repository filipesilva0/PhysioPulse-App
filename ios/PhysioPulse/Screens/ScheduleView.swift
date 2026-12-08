import SwiftUI

/// Agenda: seven days from the chosen date, one section per day. Pick a day with the date button, go back to
/// today, and choose your own schedule or everyone's (therapists start with their own).
struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var day = Dates.startOfDay(Date())
    @State private var everyone: Bool?
    @State private var list: [Appointment]?
    @State private var error: String?
    @State private var actionError: String?
    @State private var marked = 0
    @State private var failed = 0

    private var showAll: Bool { everyone ?? (model.me?.role != "therapist") }

    private struct Day: Identifiable { var date: Date; var items: [Appointment]; var id: Date { date } }

    private var days: [Day] {
        let visible = (list ?? []).filter { $0.status != "cancelled" && (showAll || $0.therapistId == model.me?.id || ($0.kind == "block" && $0.therapistId == nil)) }
        return (0..<7).map { i in
            let d = Dates.addDays(day, i)
            return Day(date: d, items: visible.filter { Calendar.current.isDate($0.start, inSameDayAs: d) }.sorted { $0.startsAt < $1.startsAt })
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Group {
                if list != nil {
                    ForEach(days) { day in
                        let d = day.date, items = day.items
                        Section {
                            if items.isEmpty {
                                Text(L("Nada marcado", "Nothing booked")).foregroundStyle(.secondary)
                            }
                            ForEach(items) { a in
                                NavigationLink(value: Route.appointment(a)) { AppointmentRow(a: a, showTherapist: showAll) }
                                    .modifier(ApptSwipes(a: a) { s in Task { await mark(a, s) } })
                            }
                        } header: {
                            Text(Calendar.current.isDateInToday(d) || Calendar.current.isDateInTomorrow(d) ? "\(Fmt.relDay(d)) · \(Fmt.shortDate(d))" : Fmt.longDay(d))
                                .foregroundStyle(Calendar.current.isDateInToday(d) ? Color.red : Color.secondary)
                        }
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .overlay { LoadState(loading: list == nil, error: list == nil ? error : nil, empty: false, emptyTitle: "", emptyIcon: "", retry: load) }
            .pageBackground()
            .navigationTitle(L("Agenda", "Schedule"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L("Hoje", "Today")) { day = Dates.startOfDay(Date()) }
                        .disabled(Calendar.current.isDateInToday(day))
                }
                ToolbarItem(placement: .principal) {
                    DatePicker(L("Dia", "Day"), selection: Binding(get: { day }, set: { day = Dates.startOfDay($0) }), displayedComponents: .date)
                        .labelsHidden()
                }
                if model.me?.role != "reception" {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker(L("Mostrar", "Show"), selection: Binding(get: { showAll }, set: { everyone = $0 })) {
                                Text(L("A minha agenda", "My Schedule")).tag(false)
                                Text(L("Toda a equipa", "Everyone")).tag(true)
                            }
                        } label: {
                            Label(L("Mostrar", "Show"), systemImage: showAll ? "person.2" : "person")
                        }
                    }
                }
            }
            .routes()
            .refreshable { await load() }
            .task(id: day) { await load() }
            .reloadOnChange(load)
            .sensoryFeedback(.success, trigger: marked)
            .sensoryFeedback(.error, trigger: failed)
            .errorAlert($actionError)
        }
    }

    private func load() async {
        do {
            list = try await API.shared.get("/appointments?from=\(q(Dates.iso(day)))&to=\(q(Dates.iso(Dates.addDays(day, 7))))")
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func mark(_ a: Appointment, _ status: String) async {
        do { try await ApptActions.mark(a, status); marked += 1 } catch { actionError = error.localizedDescription; failed += 1 }
    }
}
