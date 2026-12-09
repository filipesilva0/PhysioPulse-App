import SwiftUI

/// Utentes: search as you type (name, number or phone), then the patient's file.
struct PatientsView: View {
    @State private var path = NavigationPath()
    @State private var query = ""
    @State private var list: [PatientRow]?
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Group {
                ForEach(list ?? []) { p in
                    NavigationLink(value: Route.patient(id: p.id, name: p.name)) {
                        HStack(spacing: 12) {
                            if p.isInstitution {
                                Image(systemName: "building.2")
                                    .font(.body)
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name)
                                Text(detail(p)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let l = list, l.count >= 200 {
                    Text(L("Primeiros 200. Procure para ver outros.", "First 200. Search for others.")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Theme.card)
            }
            .overlay {
                LoadState(loading: list == nil, error: list == nil ? error : nil, empty: list?.isEmpty == true,
                          emptyTitle: query.isEmpty ? L("Ainda não há utentes", "No Patients Yet") : L("Nenhum utente encontrado", "No Patients Found"),
                          emptyIcon: "person.2", retry: load)
            }
            .pageBackground()
            .navigationTitle(L("Utentes", "Patients"))
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Nome, número ou telefone", "Name, number or phone"))
            .autocorrectionDisabled()
            .routes()
            .refreshable { await load() }
            .task(id: query) {
                // A moment after the last key.
                if !query.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
                if Task.isCancelled { return }
                await load()
                openDemo()
            }
        }
    }

    private func detail(_ p: PatientRow) -> String {
        if p.isInstitution {
            let n = p.members ?? 0
            return [L("Instituição", "Institution"), n == 1 ? L("1 criança", "1 child") : L("\(n) crianças", "\(n) children")].joined(separator: " · ")
        }
        var parts = ["N.º \(Fmt.number(p.number))"]
        if let i = p.institutionName { parts.append(i) }
        if let n = Dates.parse(p.nextAt) { parts.append(Fmt.when(n)) }
        if let plan = p.plan { parts.append(Prefs.shared.lang == .en ? plan.nameEn : plan.namePt) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        let t = query.trimmed
        do {
            list = try await API.shared.get("/patients?limit=200" + (t.isEmpty ? "" : "&q=\(q(t))"))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openDemo() {
        guard Demo.on, path.isEmpty, Demo.arg("-demoTab") == "patients", let o = Demo.arg("-demoOpen") else { return }
        if o == "patient" || o == "note" { path.append(Route.patient(id: "p3", name: "Rosa Fernandes")) }
    }
}
