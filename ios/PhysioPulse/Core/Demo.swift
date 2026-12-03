import Foundation

/// Invented data for screenshots in the Simulator (launched with `-demo`; see ios/tools/screenshots.sh).
/// Never in a build for a real iPhone: `on` is false outside the Simulator.
enum Demo {
    #if targetEnvironment(simulator)
    static let on = ProcessInfo.processInfo.arguments.contains("-demo")
    #else
    static let on = false
    #endif

    /// The tab to open on start (`-demoTab schedule`), and a screen to push (`-demoOpen patient|appointment|note`).
    static func arg(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static let me = Me(id: "t1", email: "filipa@clinica.pt", name: "Filipa Sousa", role: "owner", aiEnabled: true)

    private static func at(_ day: Int, _ h: Int, _ m: Int) -> String {
        let d = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Dates.addDays(Date(), day)) ?? Date()
        return Dates.iso(d)
    }

    private static func appt(_ id: String, _ day: Int, _ h: Int, _ m: Int, _ mins: Int, _ kind: String, _ status: String, _ pid: String?, _ name: String?, therapist: (String, String) = ("t1", "Filipa Sousa"), address: String = "", note: String = "") -> [String: Any] {
        let start = Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Dates.addDays(Date(), day)) ?? Date()
        return ["id": id, "kind": kind, "starts_at": Dates.iso(start), "ends_at": Dates.iso(start.addingTimeInterval(Double(mins) * 60)), "status": status,
                "therapist_id": therapist.0, "therapist_name": therapist.1, "patient_id": pid as Any, "patient_name": name as Any, "patient_number": 12,
                "title": "", "color": "", "address": address, "travel_minutes": kind == "home" ? 15 : 0, "capacity": NSNull(), "admin_note": note, "attendees": NSNull()]
    }

    static var appointments: [[String: Any]] {
        let ana = ("t2", "Ana Rocha")
        var a: [[String: Any]] = []
        for d in 0..<7 {
            a.append(appt("a\(d)1", d, 9, 0, 45, d == 0 ? "assessment" : "session", d == 0 ? "done" : "booked", "p1", "Marta Pereira"))
            a.append(appt("a\(d)2", d, 10, 0, 45, "session", "booked", "p2", "João Carvalho", note: d == 0 ? "Traz o relatório da ressonância" : ""))
            if d % 2 == 0 { a.append(appt("a\(d)3", d, 11, 30, 60, "home", "booked", "p3", "Rosa Fernandes", address: "Rua das Flores 12, 2.º Esq., Lisboa")) }
            a.append(appt("a\(d)4", d, 14, 0, 45, "session", "booked", "p4", "Tiago Martins", therapist: ana))
            a.append(appt("a\(d)5", d, 16, 0, 45, "session", "booked", "p5", "Inês Lopes"))
        }
        return a
    }

    static func json(_ method: String, _ path: String) -> Any {
        let p = path.split(separator: "?").first.map(String.init) ?? path
        if method != "GET" { return ["ok": true, "id": "new", "signed_at": Dates.iso(Date())] }
        switch p {
        case "/me": return ["id": me.id, "email": me.email, "name": me.name, "role": me.role, "ai_enabled": true]
        case "/appointments": return appointments
        case "/alerts": return ["devices": [["id": "d1", "name": "MacBook da receção", "code": "K7Q-M2X", "kind": "computer", "requested_by_name": "Rita Gomes"]]]
        case "/patients":
            return [["id": "p1", "number": 12, "name": "Marta Pereira", "phone": "912 345 678", "therapist_name": "Filipa Sousa", "next_at": at(1, 9, 0), "plan": ["name_pt": "Pacote 10 sessões", "name_en": "10-session pack", "kind": "pack", "remaining": 6]],
                    ["id": "p2", "number": 31, "name": "João Carvalho", "phone": "913 222 111", "therapist_name": "Filipa Sousa", "next_at": at(0, 10, 0), "plan": NSNull()],
                    ["id": "p3", "number": 44, "name": "Rosa Fernandes", "phone": "961 000 222", "therapist_name": "Filipa Sousa", "next_at": at(0, 11, 30), "plan": NSNull()],
                    ["id": "p4", "number": 52, "name": "Tiago Martins", "phone": NSNull(), "therapist_name": "Ana Rocha", "next_at": at(0, 14, 0), "plan": NSNull()],
                    ["id": "p5", "number": 60, "name": "Inês Lopes", "phone": "934 555 666", "therapist_name": "Filipa Sousa", "next_at": at(0, 16, 0), "plan": ["name_pt": "Mensalidade", "name_en": "Monthly plan", "kind": "monthly", "remaining": NSNull()]]]
        case "/staff/t1/phones": return [["id": "s1", "name": "iPhone", "code": "P4K-9TW", "expires_at": at(27, 12, 0), "this_device": true]]
        case "/status": return ["setup_needed": false, "clinic": "Clínica", "version": "0.25.0"]
        default:
            if p.hasSuffix("/recordings") {
                return [["id": "r1", "status": "ready", "seconds": 1820, "template": "lowback", "error": NSNull(), "note_id": NSNull(), "created_by_name": "Filipa Sousa", "created_at": at(-1, 10, 50)]]
            }
            if p.hasPrefix("/patients/") { return patientFile }
            if p.hasPrefix("/recordings/") {
                return ["id": "r1", "template": "lowback", "report": "Refere menos dor ao levantar-se da cadeira. Fez marcha com andarilho no corredor e subiu 8 degraus com apoio.",
                        "plan": "Manter exercícios de fortalecimento e treino de escadas; reavaliar na próxima visita.", "values": ["pain": 4, "slr": "Negativo"]]
            }
            return [:] as [String: Any]
        }
    }

    static var patientFile: [String: Any] {
        ["view": "full",
         "patient": ["id": "p3", "number": 44, "name": "Rosa Fernandes", "birth_date": "1952-04-18", "phone": "961 000 222", "email": "rosa.f@exemplo.pt",
                     "address": "Rua das Flores 12, 2.º Esq., Lisboa", "guardian_name": NSNull(), "guardian_phone": NSNull(), "therapist_name": "Filipa Sousa",
                     "admin_note": "Tocar à campainha duas vezes."],
         "consents": [["id": "c1", "kind": "treatment", "granted": true, "state": "valid"], ["id": "c2", "kind": "data", "granted": true, "state": "valid"]],
         "appointments": [["id": "f1", "kind": "home", "starts_at": at(0, 11, 30), "ends_at": at(0, 12, 30), "status": "booked", "therapist_name": "Filipa Sousa"],
                          ["id": "f2", "kind": "home", "starts_at": at(2, 11, 30), "ends_at": at(2, 12, 30), "status": "booked", "therapist_name": "Filipa Sousa"],
                          ["id": "f0", "kind": "home", "starts_at": at(-5, 11, 30), "ends_at": at(-5, 12, 30), "status": "done", "therapist_name": "Filipa Sousa"]],
         "prescriptions": [["id": "rx1", "doctor": "Dr. Nuno Alves", "specialty": "Ortopedia", "valid_until": "2027-01-31", "sessions_total": 10, "remaining": 2]],
         "anamnesis": ["main_complaint": "Dor lombar com irradiação para a perna direita depois de uma queda em casa.", "history": "", "medication": "Paracetamol 1 g se necessário",
                       "medical_history": "Osteoporose", "goals": "Voltar a subir as escadas do prédio sem ajuda.", "regions": [], "red_flags": ["Queda recente"]],
         "notes": [["id": "n2", "appointment_id": NSNull(), "template": "lowback", "blocks": [["type": "slider", "key": "pain", "label": "Dor (0–10)", "value": 5, "min": 0, "max": 10]],
                    "text": "Mais confiante na marcha com andarilho. Subiu 6 degraus com apoio no corrimão.", "created_at": at(-5, 12, 40), "created_by": "t1", "created_by_name": "Filipa Sousa",
                    "signed_at": at(-5, 12, 45), "signed_by_name": "Filipa Sousa"]],
         "tests": [["id": "t1", "test_code": "odi", "score": 38, "max_score": 100, "taken_on": "2026-11-20"]],
         "plans": [["id": "pl1", "kind": "pack", "name_pt": "Pacote 10 domicílios", "name_en": "10 home visits", "status": "active", "sessions": 10, "remaining": 4, "used_month": 3]]]
    }
}
