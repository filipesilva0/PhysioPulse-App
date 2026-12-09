import SwiftUI
import LocalAuthentication

/// Sign-in on the iPhone. It opens on Entrar (email and password); Criar conta (with the owner's invite code) is the
/// secondary path, linked at the bottom. Then the 6-digit code and (the first time) the owner's approval of this
/// iPhone from a computer. Same server steps as the desktop (claude/ARCHITECTURE.md › Sign-in flow); the phone never
/// asks to be a "trusted computer": its session lasts 30 days behind Face ID.
///
/// The server address is asked inside the first form only until the app knows it; after that it's a small
/// "Servidor" link under the button (a native sheet changes it).
struct SignInView: View {
    @Environment(AppModel.self) private var model

    private enum Step: Equatable {
        case login
        case signup
        case code(challenge: String)
        case enrol(challenge: String, secret: String, uri: String)
        case pending(code: String, name: String, owner: Bool)
    }

    @State private var step: Step = .login
    @State private var server = API.shared.base
    @State private var address = ""
    @State private var clinic = ""
    @State private var invite = ""
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var password2 = ""
    @State private var code = ""
    @State private var recovery = ""
    @State private var busy = false
    @State private var error: String?
    @State private var failed = 0
    @State private var signedIn = 0
    @State private var showServer = false
    @FocusState private var focus: Field?
    private enum Field { case address, invite, name, email, password, password2, code, recovery }

    private struct Reply: Decodable {
        struct Enrol: Decodable { var challenge: String; var otpauthUri: String; var secret: String }
        struct Device: Decodable { var code: String; var name: String }
        var next: String?
        var challenge: String?
        var enrol: Enrol?
        var staff: Me?
        var device: Device?
        var owner: Bool?
        // POST /auth/signup answers with the enrolment itself.
        var otpauthUri: String?
        var secret: String?
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 0) {
                        // Centred in the screen (a little above the middle) when it fits; scrolls when it doesn't.
                        Spacer(minLength: 0)
                        header
                        Group {
                            switch step {
                            case .login: loginForm
                            case .signup: signupForm
                            case .code: codeForm(enrolling: nil)
                            case .enrol(_, let secret, let uri): codeForm(enrolling: (secret, uri))
                            case .pending(let c, let n, let owner): pendingForm(code: c, name: n, owner: owner)
                            }
                        }
                        .padding(.top, 36)
                        Spacer(minLength: 0)
                        Spacer(minLength: 0).frame(maxHeight: 48)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 480)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { switchLink }
            .toolbar {
                if compact {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { back() } label: { Label(L("Voltar", "Back"), systemImage: "chevron.backward") }
                            .disabled(busy)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: step)
            .sensoryFeedback(.success, trigger: signedIn)
            .sensoryFeedback(.error, trigger: failed)
            .sheet(isPresented: $showServer) {
                ServerSheet(start: server ?? "") { st in
                    server = API.shared.base
                    clinic = st.clinic ?? ""
                }
            }
            .onAppear {
                if let u = model.user { email = u.email }
                if server != nil { Task { await refreshClinic() } }
                if Demo.on {
                    if Demo.arg("-demoStep") == "signup" { step = .signup }
                    if Demo.arg("-demoStep") != "signup" { email = "filipa@clinica.pt"; password = "demonstração" } else { email = "" }
                }
            }
        }
    }

    // ───────── header and footer ─────────

    private var header: some View {
        VStack(spacing: 10) {
            BrandMark(height: compact ? 36 : 52)
                .padding(.bottom, 14)
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, compact ? 16 : 32)
    }

    /// The code and approval steps sit under a navigation bar with Back: a smaller logo, less space.
    private var compact: Bool {
        switch step { case .login, .signup: return false; default: return true }
    }

    private var title: String {
        switch step {
        case .login: return L("Olá de novo", "Welcome Back")
        case .signup: return L("Criar conta", "Create Account")
        case .code: return L("Código de 6 dígitos", "6-Digit Code")
        case .enrol: return L("Verificação em dois passos", "Two-Step Verification")
        case .pending: return L("À espera de aprovação", "Waiting for Approval")
        }
    }

    private var subtitle: String? {
        switch step {
        case .login:
            return clinic.isEmpty ? L("Entre com a sua conta da clínica.", "Sign in with your clinic account.")
                                  : L("Entre com a sua conta de \(clinic).", "Sign in with your \(clinic) account.")
        case .signup:
            return L("Use o código de convite que recebeu do responsável da clínica.", "Use the invite code the clinic owner gave you.")
        case .code:
            return L("Escreva o código que aparece na sua app de autenticação.", "Type the code your authenticator app shows.")
        case .enrol:
            return L("A sua conta ainda não tem verificação em dois passos. Adicione-a na app de autenticação e escreva o código que aparece.",
                     "Your account doesn’t have two-step verification yet. Add it to your authenticator app and type the code it shows.")
        case .pending:
            return nil
        }
    }

    /// "Ainda não tem conta? Criar conta" under Entrar, and the way back under Criar conta.
    @ViewBuilder private var switchLink: some View {
        switch step {
        case .login, .signup:
            let login = step == .login
            HStack(spacing: 6) {
                Text(login ? L("Ainda não tem conta?", "Don’t have an account?") : L("Já tem conta?", "Already have an account?"))
                    .foregroundStyle(.secondary)
                Button(login ? L("Criar conta", "Create Account") : L("Entrar", "Sign In")) {
                    error = nil
                    step = login ? .signup : .login
                    focus = nil
                }
                .fontWeight(.semibold)
                .tint(Theme.accent)
                .frame(minHeight: 44)
                .disabled(busy)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
            .background(Theme.page.ignoresSafeArea())
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var messages: some View {
        if let n = model.notice, step == .login || step == .signup {
            Label(n, systemImage: "info.circle")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // ───────── Entrar (first) and Criar conta (second) ─────────

    @ViewBuilder private var addressField: some View {
        if server == nil {
            IconField(symbol: "server.rack", title: L("Endereço do servidor", "Server address"), text: $address,
                      content: .URL, keyboard: .URL, onSubmit: { focus = step == .signup ? .invite : .email })
                .focused($focus, equals: .address)
        }
    }

    /// Under the button once the address is known: where this iPhone signs in, and a way to change it.
    @ViewBuilder private var serverLink: some View {
        if let s = server {
            Button { showServer = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "server.rack").imageScale(.small)
                    Text(s.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)).lineLimit(1).truncationMode(.middle)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Servidor", "Server"))
            .accessibilityValue(s)
            .accessibilityHint(L("Muda o servidor.", "Changes the server."))
            .disabled(busy)
        } else {
            Text(L("O endereço da clínica, ou 192.168.1.64:8095 na rede da clínica.", "The clinic’s address, or 192.168.1.64:8095 on the clinic’s network."))
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private var loginForm: some View {
        VStack(spacing: 12) {
            messages
            addressField
            IconField(symbol: "envelope.fill", title: L("Email", "Email"), text: $email,
                      content: .username, keyboard: .emailAddress, onSubmit: { focus = .password })
                .focused($focus, equals: .email)
            IconField(symbol: "lock.fill", title: L("Palavra-passe", "Password"), text: $password, secure: true,
                      content: .password, submit: .go, onSubmit: { Task { await login() } })
                .focused($focus, equals: .password)
            Button(L("Entrar", "Sign In")) { Task { await login() } }
                .buttonStyle(PillButtonStyle(busy: busy))
                .disabled(busy || !canLogin)
                .padding(.top, 16)
            serverLink
        }
    }

    private var signupForm: some View {
        VStack(spacing: 12) {
            messages
            addressField
            IconField(symbol: "ticket.fill", title: L("Código de convite", "Invite code"), text: $invite,
                      caps: .characters, onSubmit: { focus = .name })
                .focused($focus, equals: .invite)
            IconField(symbol: "person.fill", title: L("Nome", "Name"), text: $name,
                      content: .name, caps: .words, onSubmit: { focus = .email })
                .focused($focus, equals: .name)
            IconField(symbol: "envelope.fill", title: L("Email", "Email"), text: $email,
                      content: .username, keyboard: .emailAddress, onSubmit: { focus = .password })
                .focused($focus, equals: .email)
            IconField(symbol: "lock.fill", title: L("Palavra-passe (12 caracteres ou mais)", "Password (12 characters or more)"), text: $password, secure: true,
                      content: .newPassword, onSubmit: { focus = .password2 })
                .focused($focus, equals: .password)
            IconField(symbol: "lock.fill", title: L("Confirmar palavra-passe", "Confirm password"), text: $password2, secure: true,
                      content: .newPassword, submit: .go, onSubmit: { Task { await signup() } })
                .focused($focus, equals: .password2)
            Button(L("Criar conta", "Create Account")) { Task { await signup() } }
                .buttonStyle(PillButtonStyle(busy: busy))
                .disabled(busy || !canSignup)
                .padding(.top, 16)
            serverLink
        }
    }

    private var canLogin: Bool { (server != nil || !address.trimmed.isEmpty) && !email.trimmed.isEmpty && !password.isEmpty }
    private var canSignup: Bool {
        (server != nil || !address.trimmed.isEmpty) && !invite.trimmed.isEmpty && !name.trimmed.isEmpty && !email.trimmed.isEmpty
            && !password.isEmpty && !password2.isEmpty
    }

    // ───────── the 6-digit code ─────────

    private func codeForm(enrolling: (secret: String, uri: String)?) -> some View {
        VStack(spacing: 12) {
            if let e = enrolling {
                if let url = URL(string: e.uri) {
                    Link(destination: url) {
                        Label(L("Adicionar à app de autenticação", "Add to Authenticator App"), systemImage: "key.viewfinder")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Capsule().strokeBorder(Theme.accent, lineWidth: 1.5))
                    }
                    .tint(Theme.accent)
                }
                VStack(spacing: 4) {
                    Text(L("Ou copie a chave", "Or copy the key")).font(.footnote).foregroundStyle(.secondary)
                    Text(e.secret).font(.callout.monospaced()).textSelection(.enabled).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.field))
                .padding(.bottom, 12)
            }
            messages
            IconField(symbol: "number", title: L("Código", "Code"), text: $code, content: .oneTimeCode, keyboard: .numberPad)
                .font(.title3.monospacedDigit())
                .focused($focus, equals: .code)
                .onChange(of: code) { _, v in
                    let d = String(v.filter(\.isNumber).prefix(6))
                    if d != v { code = d }
                    if d.count == 6, !busy { Task { await verifyCurrent() } }
                }
            Button(L("Confirmar", "Confirm")) { Task { await verifyCurrent() } }
                .buttonStyle(PillButtonStyle(busy: busy))
                .disabled(busy || code.count != 6)
                .padding(.top, 16)
        }
        .onAppear { focus = .code }
    }

    // ───────── waiting for the owner ─────────

    private func pendingForm(code: String, name: String, owner: Bool) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text(code).font(.largeTitle.monospaced().weight(.semibold)).foregroundStyle(Theme.ink).textSelection(.enabled)
                Text(name).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.field))
            .accessibilityElement(children: .combine)

            HStack(spacing: 8) {
                ProgressView()
                Text(L("À espera…", "Waiting…")).foregroundStyle(.secondary)
            }
            .font(.subheadline)

            Text(owner
                 ? L("Aprove este iPhone num computador já aprovado (Hoje ou Definições › Dispositivos): confirme que mostra este código. Entra sozinho quando for aprovado.",
                     "Approve this iPhone on a computer that is already approved (Today or Settings › Devices): check it shows this code. You’re signed in as soon as it’s approved.")
                 : L("Peça ao responsável da clínica que aprove este iPhone em Definições › Dispositivos, e que confirme este código. Entra sozinho quando for aprovado.",
                     "Ask the clinic owner to approve this iPhone in Settings › Devices, and to check this code. You’re signed in as soon as it’s approved."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            messages

            if owner {
                VStack(spacing: 12) {
                    Text(L("Sem computador à mão? Um dos códigos de recuperação impressos aprova este iPhone. Cada código só serve uma vez.",
                           "No computer at hand? One of your printed recovery codes approves this iPhone. Each code works once."))
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    IconField(symbol: "key.fill", title: L("Código de recuperação", "Recovery code"), text: $recovery, caps: .characters,
                              submit: .go, onSubmit: { Task { await recover() } })
                        .focused($focus, equals: .recovery)
                    Button(L("Usar código", "Use Code")) { Task { await recover() } }
                        .buttonStyle(PillButtonStyle(busy: busy))
                        .disabled(busy || recovery.trimmed.isEmpty)
                }
                .padding(.top, 12)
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
        code = ""
        step = .login
    }

    private func run(_ f: () async throws -> Void) async {
        busy = true; error = nil
        defer { busy = false }
        do { try await f() } catch {
            self.error = error.localizedDescription
            failed += 1
        }
    }

    private func refreshClinic() async {
        if let st = try? await API.shared.get("/status", as: ServerStatus.self) { clinic = st.clinic ?? "" }
    }

    /// The first time, the address typed in the form: check it's a PhysioPulse server that is set up.
    private func ensureServer() async throws {
        guard server == nil else { return }
        let st = try await API.shared.connect(address)
        if st.setupNeeded {
            throw APIError.local("setup", "Este servidor ainda não está configurado. Configure-o primeiro no computador.", "This server isn’t set up yet. Set it up on the computer first.")
        }
        clinic = st.clinic ?? ""
        server = API.shared.base
    }

    private func login() async {
        guard canLogin, !busy else { return }
        focus = nil
        await run {
            try await ensureServer()
            let r = try await API.shared.send("POST", "/auth/login", ["email": email.trimmed, "password": password], as: Reply.self)
            try await handle(r)
        }
    }

    private func signup() async {
        guard canSignup, !busy else { return }
        if password.count < 12 {
            error = L("Escolha uma palavra-passe com pelo menos 12 caracteres.", "Choose a password with at least 12 characters."); failed += 1; return
        }
        if password != password2 {
            error = L("As palavras-passe não coincidem.", "The passwords don’t match."); failed += 1; return
        }
        focus = nil
        await run {
            try await ensureServer()
            let r = try await API.shared.send("POST", "/auth/signup",
                                              ["invite": invite.trimmed, "name": name.trimmed, "email": email.trimmed, "password": password], as: Reply.self)
            guard let c = r.challenge, let s = r.secret, let u = r.otpauthUri else {
                throw APIError.local("bad_answer", "O servidor respondeu de forma inesperada.", "The server gave an unexpected answer.")
            }
            password = ""; password2 = ""; invite = ""
            step = .enrol(challenge: c, secret: s, uri: u)
        }
    }

    private func verifyCurrent() async {
        switch step {
        case .code(let c), .enrol(let c, _, _): await verify(c)
        default: break
        }
    }

    private func verify(_ challenge: String) async {
        guard code.count == 6, !busy else { return }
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
            step = .login
        } catch {}
    }

    private func recover() async {
        guard !recovery.trimmed.isEmpty, !busy else { return }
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

/// Changing the server (a native sheet from the "Servidor" link on the sign-in screen).
struct ServerSheet: View {
    let start: String
    let connected: (ServerStatus) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    TextField(L("Endereço", "Address"), text: $address, prompt: Text(verbatim: "physiopulse-clinica.duckdns.org"))
                        .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused).submitLabel(.go).onSubmit { Task { await connect() } }
                } footer: {
                    Text(L("O endereço da clínica, ou 192.168.1.64:8095 na rede da clínica.", "The clinic’s address, or 192.168.1.64:8095 on the clinic’s network."))
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                }
            }
            .listRowBackground(Theme.card)
            }
            .pageBackground()
            .navigationTitle(L("Servidor", "Server"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancelar", "Cancel")) { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(L("Ligar", "Connect")) { Task { await connect() } }.disabled(address.trimmed.isEmpty)
                    }
                }
            }
            .onAppear {
                address = start.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
                focused = true
            }
        }
        .presentationDetents([.medium])
    }

    private func connect() async {
        busy = true; error = nil
        defer { busy = false }
        do {
            let st = try await API.shared.connect(address)
            if st.setupNeeded {
                throw APIError.local("setup", "Este servidor ainda não está configurado. Configure-o primeiro no computador.", "This server isn’t set up yet. Set it up on the computer first.")
            }
            connected(st)
            dismiss()
        } catch { self.error = error.localizedDescription }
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
        VStack(spacing: 0) {
            BrandMark(height: 52)
                .padding(.top, 56)
            Spacer()
            if let u = model.user {
                VStack(spacing: 12) {
                    InitialsAvatar(name: u.name, size: 72)
                    VStack(spacing: 2) {
                        Text(u.name).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(u.email).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if let n = model.notice {
                Text(n).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center).padding(.top, 16)
            }
            Spacer()
            Button {
                Task { await model.unlock() }
            } label: {
                Label(model.gate == .unlocking ? L("A desbloquear…", "Unlocking…") : L("Desbloquear com \(b.0)", "Unlock with \(b.0)"), systemImage: b.1)
            }
            .buttonStyle(PillButtonStyle())
            .disabled(model.gate == .unlocking)
            Button(L("Entrar com outra conta", "Use Another Account")) { askSignOut = true }
                .font(.subheadline.weight(.semibold))
                .tint(Theme.accent)
                .frame(minHeight: 44)
                .padding(.top, 12)
                .confirmationDialog(L("Entrar com outra conta?", "Sign in with another account?"), isPresented: $askSignOut, titleVisibility: .visible) {
                    Button(L("Terminar sessão", "Sign Out"), role: .destructive) { Task { await model.signOut() } }
                } message: {
                    Text(L("Termina a sessão de quem está neste iPhone. Para voltar a entrar é preciso a palavra-passe e o código de 6 dígitos.",
                           "This signs out whoever is on this iPhone. Signing back in needs the password and the 6-digit code."))
                }
        }
        .padding(.horizontal, 24).padding(.bottom, 16)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .background(Theme.page.ignoresSafeArea())
    }
}
