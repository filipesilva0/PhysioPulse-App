import SwiftUI
import LocalAuthentication

/// Sign-in on the iPhone: the server's address, then email and password, the 6-digit code, and (the first time)
/// the owner's approval of this iPhone from a computer. Same server steps as the desktop (claude/ARCHITECTURE.md ›
/// Sign-in flow); the phone never asks to be a "trusted computer": its session lasts 30 days behind Face ID.
struct SignInView: View {
    @Environment(AppModel.self) private var model

    private enum Step: Equatable {
        case server
        case account
        case code(challenge: String)
        case enrol(challenge: String, secret: String, uri: String)
        case pending(code: String, name: String, owner: Bool)
    }

    @State private var step: Step = .server
    @State private var address = ""
    @State private var clinic = ""
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var recovery = ""
    @State private var busy = false
    @State private var error: String?
    @State private var signedIn = 0
    @FocusState private var focus: Field?
    private enum Field { case address, email, password, code, recovery }

    private struct Reply: Decodable {
        struct Enrol: Decodable { var challenge: String; var otpauthUri: String; var secret: String }
        struct Device: Decodable { var code: String; var name: String }
        var next: String?
        var challenge: String?
        var enrol: Enrol?
        var staff: Me?
        var device: Device?
        var owner: Bool?
    }

    var body: some View {
        NavigationStack {
            Form {
                if let n = model.notice, step == .server || step == .account {
                    Section { Label(n, systemImage: "info.circle").foregroundStyle(.secondary) }
                }
                switch step {
                case .server: serverStep
                case .account: accountStep
                case .code: codeStep(enrolling: nil)
                case .enrol(_, let secret, let uri): codeStep(enrolling: (secret, uri))
                case .pending(let c, let n, let owner): pendingStep(code: c, name: n, owner: owner)
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                }
            }
            .navigationTitle(title)
            .toolbar {
                if step != .server {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Voltar", "Back")) { back() }.disabled(busy)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else if let action { Button(action.0) { Task { await action.1() } }.disabled(!action.2) }
                }
            }
            .sensoryFeedback(.success, trigger: signedIn)
            .onAppear {
                if let b = API.shared.base { address = b.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression) }
                if let u = model.user { email = u.email }
                if API.shared.base != nil { step = .account; Task { await refreshClinic() } }
            }
        }
    }

    private var title: String {
        switch step {
        case .server: return L("Ligar ao servidor", "Connect to Server")
        case .account: return clinic.isEmpty ? L("Entrar", "Sign In") : clinic
        case .code: return L("Código de 6 dígitos", "6-Digit Code")
        case .enrol: return L("Verificação em dois passos", "Two-Step Verification")
        case .pending: return L("À espera de aprovação", "Waiting for Approval")
        }
    }

    /// The main action of the step (top-trailing, like every iOS form): label, what it does, enabled.
    private var action: (String, () async -> Void, Bool)? {
        switch step {
        case .server: return (L("Ligar", "Connect"), connect, !address.trimmed.isEmpty)
        case .account: return (L("Entrar", "Sign In"), login, !email.trimmed.isEmpty && !password.isEmpty)
        case .code(let c), .enrol(let c, _, _): return (L("Confirmar", "Confirm"), { await verify(c) }, code.filter(\.isNumber).count == 6)
        case .pending(_, _, let owner): return owner ? (L("Usar código", "Use Code"), recover, !recovery.trimmed.isEmpty) : nil
        }
    }

    // ───────── steps ─────────

    private var serverStep: some View {
        Section {
            TextField(L("Endereço", "Address"), text: $address, prompt: Text(verbatim: "physiopulse-clinica.duckdns.org"))
                .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($focus, equals: .address).submitLabel(.go).onSubmit { Task { await connect() } }
        } footer: {
            Text(L("O endereço da clínica, ou 192.168.1.64:8095 na rede da clínica.", "The clinic’s address, or 192.168.1.64:8095 on the clinic’s network."))
        }
    }

    private var accountStep: some View {
        Group {
            Section {
                TextField(L("Email", "Email"), text: $email)
                    .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focus, equals: .email).submitLabel(.next).onSubmit { focus = .password }
                SecureField(L("Palavra-passe", "Password"), text: $password)
                    .textContentType(.password).focused($focus, equals: .password).submitLabel(.go).onSubmit { Task { await login() } }
            }
            Section {
                Button(L("Mudar de servidor", "Change Server")) { step = .server; error = nil }
            } footer: {
                Text(API.shared.base ?? "")
            }
        }
        .onAppear { focus = email.isEmpty ? .email : .password }
    }

    private func codeStep(enrolling: (secret: String, uri: String)?) -> some View {
        Group {
            if let e = enrolling {
                Section {
                    if let url = URL(string: e.uri) {
                        Link(L("Adicionar à app de autenticação", "Add to Authenticator App"), destination: url)
                    }
                    LabeledContent(L("Chave", "Key")) { Text(e.secret).font(.body.monospaced()).textSelection(.enabled) }
                } footer: {
                    Text(L("A sua conta ainda não tem verificação em dois passos. Adicione-a na app de autenticação (ou copie a chave) e escreva o código que aparece.",
                           "Your account doesn’t have two-step verification yet. Add it to your authenticator app (or copy the key) and type the code it shows."))
                }
            }
            Section {
                TextField(L("Código", "Code"), text: $code)
                    .textContentType(.oneTimeCode).keyboardType(.numberPad).font(.title2.monospacedDigit())
                    .focused($focus, equals: .code)
                    .onChange(of: code) { _, v in
                        let d = String(v.filter(\.isNumber).prefix(6))
                        if d != v { code = d }
                        if d.count == 6, let a = action, !busy { Task { await a.1() } }
                    }
            } footer: {
                Text(L("O código de 6 dígitos da sua app de autenticação.", "The 6-digit code from your authenticator app."))
            }
        }
        .onAppear { focus = .code }
    }

    private func pendingStep(code: String, name: String, owner: Bool) -> some View {
        Group {
            Section {
                VStack(spacing: 8) {
                    Text(code).font(.largeTitle.monospaced().bold()).textSelection(.enabled)
                    Text(name).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            } footer: {
                Text(owner
                     ? L("Aprove este iPhone num computador já aprovado (Hoje ou Definições › Dispositivos): confirme que mostra este código. Entra sozinho quando for aprovado.",
                         "Approve this iPhone on a computer that is already approved (Today or Settings › Devices): check it shows this code. You’re signed in as soon as it’s approved.")
                     : L("Peça ao responsável da clínica que aprove este iPhone em Definições › Dispositivos, e que confirme este código. Entra sozinho quando for aprovado.",
                         "Ask the clinic owner to approve this iPhone in Settings › Devices, and to check this code. You’re signed in as soon as it’s approved."))
            }
            if owner {
                Section {
                    TextField(L("Código de recuperação", "Recovery code"), text: $recovery)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled().focused($focus, equals: .recovery)
                } header: {
                    Text(L("Sem computador à mão?", "No computer at hand?"))
                } footer: {
                    Text(L("Um dos códigos de recuperação impressos aprova este iPhone. Cada código só serve uma vez.", "One of your printed recovery codes approves this iPhone. Each code works once."))
                }
            }
        }
        .task(id: code) {
            // Ask every 5 s until the owner approves (or declines) this iPhone.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                await poll()
            }
        }
    }

    // ───────── actions ─────────

    private func back() {
        error = nil
        switch step {
        case .server, .account: step = .server
        default: step = .account; code = ""
        }
    }

    private func run(_ f: () async throws -> Void) async {
        busy = true; error = nil
        defer { busy = false }
        do { try await f() } catch { self.error = error.localizedDescription }
    }

    private func refreshClinic() async {
        if let st = try? await API.shared.get("/status", as: ServerStatus.self) { clinic = st.clinic ?? "" }
    }

    private func connect() async {
        await run {
            let st = try await API.shared.connect(address)
            if st.setupNeeded {
                throw APIError.local("setup", "Este servidor ainda não está configurado. Configure-o primeiro no computador.", "This server isn’t set up yet. Set it up on the computer first.")
            }
            clinic = st.clinic ?? ""
            step = .account
        }
    }

    private func login() async {
        await run {
            let r = try await API.shared.send("POST", "/auth/login", ["email": email.trimmed, "password": password], as: Reply.self)
            try await handle(r)
        }
    }

    private func verify(_ challenge: String) async {
        await run {
            let r = try await API.shared.send("POST", "/auth/verify", ["challenge": challenge, "code": code], as: Reply.self)
            code = ""
            try await handle(r)
        }
    }

    private func poll() async {
        do {
            let r = try await API.shared.send("POST", "/auth/pending", [:], as: Reply.self)
            if r.next != "pending" { try await handle(r) }
        } catch let e as APIError where e.status != 0 {
            error = e.message
            step = .account
        } catch {}
    }

    private func recover() async {
        await run {
            let r = try await API.shared.send("POST", "/auth/pending/recover", ["recovery_code": recovery.trimmed], as: Reply.self)
            recovery = ""
            try await handle(r)
        }
    }

    private func handle(_ r: Reply) async throws {
        if let staff = r.staff, API.shared.hasToken {
            password = ""
            try model.signedIn(staff)
            signedIn += 1
            return
        }
        switch r.next {
        case "code": if let c = r.challenge { step = .code(challenge: c) }
        case "enrol": if let e = r.enrol { step = .enrol(challenge: e.challenge, secret: e.secret, uri: e.otpauthUri) }
        case "pending": if let d = r.device { step = .pending(code: d.code, name: d.name, owner: r.owner ?? false) }
        default: throw APIError.local("bad_answer", "O servidor respondeu de forma inesperada.", "The server gave an unexpected answer.")
        }
    }
}

/// The lock screen: Face ID (or the passcode) every time the app comes back.
struct LockView: View {
    @Environment(AppModel.self) private var model
    @State private var askSignOut = false

    private var biometry: (String, String) {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch c.biometryType {
        case .touchID: return ("Touch ID", "touchid")
        case .faceID: return ("Face ID", "faceid")
        default: return (L("código", "passcode"), "lock")
        }
    }

    var body: some View {
        let b = biometry
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: b.1).font(.system(size: 56, weight: .light)).foregroundStyle(.tint).accessibilityHidden(true)
            Text(verbatim: "PhysioPulse").font(.largeTitle.bold())
            if let u = model.user {
                VStack(spacing: 2) {
                    Text(u.name).font(.headline)
                    Text(u.email).foregroundStyle(.secondary)
                }
            }
            if let n = model.notice { Text(n).foregroundStyle(.red).multilineTextAlignment(.center).padding(.horizontal) }
            Spacer()
            Button {
                Task { await model.unlock() }
            } label: {
                Text(model.gate == .unlocking ? L("A desbloquear…", "Unlocking…") : L("Desbloquear com \(b.0)", "Unlock with \(b.0)"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(model.gate == .unlocking)
            Button(L("Entrar com outra conta", "Use Another Account"), role: .destructive) { askSignOut = true }
                .controlSize(.large)
                .confirmationDialog(L("Entrar com outra conta?", "Sign in with another account?"), isPresented: $askSignOut, titleVisibility: .visible) {
                    Button(L("Terminar sessão", "Sign Out"), role: .destructive) { Task { await model.signOut() } }
                } message: {
                    Text(L("Termina a sessão de quem está neste iPhone. Para voltar a entrar é preciso a palavra-passe e o código de 6 dígitos.",
                           "This signs out whoever is on this iPhone. Signing back in needs the password and the 6-digit code."))
                }
        }
        .padding(.horizontal, 24).padding(.bottom, 24)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}
