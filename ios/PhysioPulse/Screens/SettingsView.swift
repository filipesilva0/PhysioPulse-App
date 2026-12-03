import SwiftUI

/// Definições: who you are, this iPhone (signed in until, server), language, updates, Sign Out.
/// Everything else about the account is changed on the computer.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var phone: PhoneSession?
    @State private var serverVersion: String?
    @State private var askSignOut = false
    @State private var checking = false
    @State private var latest: Updates.Latest?
    @State private var checkError: String?
    @State private var showHow = false

    var body: some View {
        @Bindable var prefs = Prefs.shared
        NavigationStack {
            Form {
                if let me = model.me {
                    Section {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(me.name).font(.headline)
                            Text(me.email).foregroundStyle(.secondary)
                            Text(Labels.role(me.role)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                }

                Section(L("Este iPhone", "This iPhone")) {
                    LabeledContent(L("Nome", "Name"), value: phone?.name ?? "iPhone")
                    if let c = phone?.code { LabeledContent(L("Código", "Code"), value: c) }
                    LabeledContent(L("Sessão válida até", "Signed in until"), value: Dates.parse(phone?.expiresAt).map(Fmt.date) ?? "—")
                    LabeledContent(L("Servidor", "Server"), value: (API.shared.base ?? "—").replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression))
                }

                Section {
                    Picker(L("Idioma", "Language"), selection: $prefs.lang) {
                        ForEach(Lang.allCases) { Text($0.name).tag($0) }
                    }
                }

                Section {
                    LabeledContent(L("Versão", "Version"), value: Updates.installed)
                    if let e = Updates.expires {
                        LabeledContent(L("Abre até", "Opens until")) {
                            Text("\(Fmt.date(e)), \(Fmt.time(e))").foregroundStyle(e.timeIntervalSinceNow < 2 * 86_400 ? Color.orange : Color.secondary)
                        }
                    }
                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            Text(L("Procurar atualizações", "Check for Updates"))
                            if checking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(checking)
                    if let l = latest {
                        if Updates.isNewer(l.version, than: Updates.installed) {
                            Button { showHow = true } label: {
                                LabeledContent {
                                    Text(L("Como instalar", "How to Install"))
                                } label: {
                                    Text(L("Versão \(l.version) disponível", "Version \(l.version) available"))
                                    if !l.notes.isEmpty { Text(l.notes) }
                                }
                            }
                            .foregroundStyle(.primary)
                        } else {
                            Label(L("Tem a versão mais recente.", "You have the latest version."), systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let checkError { Text(checkError).foregroundStyle(.red) }
                } header: {
                    Text(L("Atualizações", "Updates"))
                } footer: {
                    Text(L("Com uma conta Apple gratuita, o iPhone não instala atualizações sozinho e a app deixa de abrir ao fim de 7 dias. No Mac, abra “Atualizar iPhone”: instala a versão nova e renova os 7 dias.",
                           "With a free Apple account, the iPhone can’t install updates by itself, and the app stops opening after 7 days. On the Mac, open “Update iPhone”: it installs the new version and renews the 7 days."))
                }

                Section {
                    Button(L("Terminar sessão…", "Sign Out…"), role: .destructive) { askSignOut = true }
                        .confirmationDialog(L("Terminar sessão neste iPhone?", "Sign out on this iPhone?"), isPresented: $askSignOut, titleVisibility: .visible) {
                            Button(L("Terminar sessão", "Sign Out"), role: .destructive) { Task { await model.signOut() } }
                        } message: {
                            Text(L("Para voltar a entrar precisa da palavra-passe e do código de 6 dígitos.", "To sign back in you’ll need your password and the 6-digit code."))
                        }
                } footer: {
                    Text(verbatim: "PhysioPulse \(Updates.installed)" + (serverVersion.map { " · " + L("servidor", "server") + " \($0)" } ?? ""))
                }
            }
            .navigationTitle(L("Definições", "Settings"))
            .task { await load() }
            .sheet(isPresented: $showHow) { HowToUpdate() }
        }
    }

    private func load() async {
        guard let id = model.me?.id else { return }
        if let list = try? await API.shared.get("/staff/\(id)/phones", as: [PhoneSession].self) { phone = list.first { $0.thisDevice } }
        serverVersion = (try? await API.shared.get("/status", as: ServerStatus.self))?.version
    }

    private func check() async {
        checking = true; checkError = nil
        defer { checking = false }
        do { latest = try await Updates.latest() } catch {
            checkError = L("Não foi possível ver se há uma versão nova. Verifique a ligação à internet.", "Couldn’t check for a new version. Check the internet connection.")
        }
    }
}

/// The steps on the Mac (free Apple account: an app can't install itself).
struct HowToUpdate: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(L("Ligue o iPhone ao Mac com o cabo (ou deixe-os na mesma rede Wi-Fi, se já o fez uma vez).", "Connect the iPhone to the Mac with the cable (or keep both on the same Wi-Fi, if you’ve done it once)."), systemImage: "1.circle")
                    Label(L("No Mac, abra a pasta PhysioPulse-App › ios e faça duplo clique em “Atualizar iPhone”.", "On the Mac, open the PhysioPulse-App › ios folder and double-click “Atualizar iPhone”."), systemImage: "2.circle")
                    Label(L("Espere que diga “Pronto”. A app abre com a versão nova e volta a contar 7 dias.", "Wait until it says “Done”. The app opens with the new version and counts 7 days again."), systemImage: "3.circle")
                } footer: {
                    Text(L("Se ligou a atualização automática, o Mac faz isto sozinho todos os dias às 13h quando o iPhone está por perto.", "If you turned on automatic updates, the Mac does this by itself every day at 1 PM when the iPhone is nearby."))
                }
            }
            .navigationTitle(L("Atualizar o iPhone", "Update the iPhone"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("OK", "OK")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
