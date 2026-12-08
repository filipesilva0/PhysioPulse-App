import Foundation
import Observation

/// Who is signed in on this phone, for the lock screen (not secret; the token is in the keychain).
struct SavedUser: Codable, Equatable {
    var name: String
    var email: String
    var server: String
}

/// The app's state: signed out, locked behind Face ID, or open.
///
/// Sign-in is password + two-step code + the owner's approval of this iPhone (phase 3), once every 30 days.
/// In between, the app asks for Face ID every time it comes back to the screen; leaving the screen drops the
/// token from memory (not while a session is being recorded, which would stop it).
@MainActor
@Observable
final class AppModel {
    enum Gate { case boot, signIn, locked, unlocking, open }

    var gate: Gate = .boot
    var me: Me?
    var user: SavedUser?
    /// Shown on the lock or sign-in screen (why it's there).
    var notice: String?
    /// Selected tab, and a patient to open from another tab.
    var tab: Tab = .today
    let recorder = Recorder()

    enum Tab: Hashable { case today, schedule, patients, settings }

    init() {
        if let d = UserDefaults.standard.data(forKey: "user"), let u = try? JSONDecoder().decode(SavedUser.self, from: d) { user = u }
        NotificationCenter.default.addObserver(forName: .physioSignedOut, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.sessionEnded() }
        }
    }

    func start() {
        if Demo.on {
            // Screenshots: `-demoGate signin` (Entrar / Criar conta) or `-demoGate locked`; otherwise the app is open.
            switch Demo.arg("-demoGate") {
            case "signin": gate = .signIn
            case "locked": user = SavedUser(name: Demo.me.name, email: Demo.me.email, server: "https://physiopulse-clinica.duckdns.org"); gate = .locked
            default: me = Demo.me; gate = .open
            }
            return
        }
        if let u = user, u.server == API.shared.base {
            Task { await unlock() }
        } else {
            gate = .signIn
        }
    }

    /// Face ID, then who is signed in. Cancelling stays on the lock screen with a button to try again.
    func unlock() async {
        guard gate != .unlocking else { return }
        gate = .unlocking
        notice = nil
        do {
            let t = try await Keychain.readToken(reason: L("Desbloquear o PhysioPulse", "Unlock PhysioPulse"))
            API.shared.setToken(t)
            me = try await API.shared.get("/me", as: Me.self)
            gate = .open
        } catch Keychain.Failure.cancelled {
            gate = .locked
        } catch Keychain.Failure.notFound {
            ended(L("A sessão neste iPhone terminou. Entre de novo com a palavra-passe e o código.", "The session on this iPhone ended. Sign in again with your password and code."))
        } catch Keychain.Failure.noPasscode {
            ended(L("Defina um código no iPhone (Definições › Face ID e código) para usar o PhysioPulse.", "Set a passcode on the iPhone (Settings › Face ID & Passcode) to use PhysioPulse."))
        } catch let e as APIError where e.status == 401 {
            ended(L("A sessão neste iPhone terminou. Entre de novo com a palavra-passe e o código.", "The session on this iPhone ended. Sign in again with your password and code."))
        } catch {
            // No connection: stay locked (the token is still good) and say why.
            API.shared.forgetTokenInMemory()
            notice = error.localizedDescription
            gate = .locked
        }
    }

    /// The app left the screen: drop the token from memory, so coming back needs Face ID again.
    func lockIfNeeded() {
        guard gate == .open, !Demo.on, !recorder.isActive else { return }
        API.shared.forgetTokenInMemory()
        gate = .locked
    }

    /// After password, code and approval.
    func signedIn(_ m: Me) throws {
        try API.shared.persistToken()
        let u = SavedUser(name: m.name, email: m.email.lowercased(), server: API.shared.base ?? "")
        user = u
        UserDefaults.standard.set(try? JSONEncoder().encode(u), forKey: "user")
        me = m
        notice = nil
        tab = .today
        gate = .open
    }

    func signOut() async {
        await recorder.discard()
        await API.shared.signOut()
        forget()
        notice = nil
        gate = .signIn
    }

    /// The server ended the session (owner signed this phone out, 30 days, phone removed).
    func sessionEnded() {
        guard gate == .open || gate == .locked || gate == .unlocking else { return }
        ended(L("A sessão neste iPhone terminou. Entre de novo.", "The session on this iPhone ended. Sign in again."))
    }

    private func ended(_ why: String) {
        Keychain.deleteToken()
        API.shared.setToken(nil)
        forget()
        notice = why
        gate = .signIn
    }

    private func forget() {
        user = nil
        me = nil
        tab = .today
        UserDefaults.standard.removeObject(forKey: "user")
    }
}
