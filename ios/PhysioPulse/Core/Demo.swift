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

    /// "@2T09:30@" → that time, 2 days from today, as the server writes it.
    private static func fill(_ s: String) -> Data {
        var out = s
        let re = try! NSRegularExpression(pattern: #"@(-?\d+)T(\d\d):(\d\d)@"#)
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            let g = { (i: Int) in String(s[Range(m.range(at: i), in: s)!]) }
            let d = Calendar.current.date(bySettingHour: Int(g(2))!, minute: Int(g(3))!, second: 0, of: Dates.addDays(Date(), Int(g(1))!)) ?? Date()
            out.replaceSubrange(Range(m.range, in: out)!, with: Dates.iso(d))
        }
        return Data(out.utf8)
    }

    private static func appt(_ id: String, _ day: Int, _ start: String, _ end: String, _ kind: String, _ status: String, _ pid: String, _ name: String,
                             therapist: String = #""t1", "therapist_name": "Filipa Sousa""#, address: String = "", note: String = "") -> String {
        #"{"id": "\#(id)", "kind": "\#(kind)", "starts_at": "@\#(day)T\#(start)@", "ends_at": "@\#(day)T\#(end)@", "status": "\#(status)", "therapist_id": \#(therapist), "patient_id": "\#(pid)", "patient_name": "\#(name)", "patient_number": 12, "title": "", "address": "\#(address)", "travel_minutes": \#(kind == "home" ? 15 : 0), "capacity": null, "admin_note": "\#(note)", "attendees": null}"#
    }

    private static var appointments: String {
        var a: [String] = []
        for d in 0..<7 {
            a.append(appt("a\(d)1", d, "09:00", "09:45", d == 0 ? "assessment" : "session", d == 0 ? "done" : "booked", "p1", "Marta Pereira"))
            a.append(appt("a\(d)2", d, "10:00", "10:45", "session", "booked", "p2", "João Carvalho", note: d == 0 ? "Traz o relatório da ressonância" : ""))
            if d % 2 == 0 { a.append(appt("a\(d)3", d, "11:30", "12:30", "home", "booked", "p3", "Rosa Fernandes", address: "Rua das Flores 12, 2.º Esq., Lisboa")) }
            a.append(appt("a\(d)4", d, "14:00", "14:45", "session", "booked", "p4", "Tiago Martins", therapist: #""t2", "therapist_name": "Ana Rocha""#))
            a.append(appt("a\(d)5", d, "16:00", "16:45", "session", "booked", "p5", "Inês Lopes"))
        }
        return "[" + a.joined(separator: ",") + "]"
    }

    static func data(_ method: String, _ path: String) -> Data {
        let p = path.split(separator: "?").first.map(String.init) ?? path
        if method != "GET" { return fill(#"{"ok": true, "id": "new", "signed_at": "@0T12:00@"}"#) }
        switch p {
        case "/me": return Data(#"{"id": "t1", "email": "filipa@clinica.pt", "name": "Filipa Sousa", "role": "owner", "ai_enabled": true}"#.utf8)
        case "/appointments": return fill(appointments)
        case "/alerts": return Data(#"{"devices": [{"id": "d1", "name": "MacBook da receção", "code": "K7Q-M2X", "kind": "computer", "requested_by_name": "Rita Gomes"}]}"#.utf8)
        case "/patients": return fill(#"""
            [{"id": "p1", "number": 12, "name": "Marta Pereira", "phone": "912 345 678", "therapist_name": "Filipa Sousa", "next_at": "@1T09:00@", "plan": {"name_pt": "Pacote 10 sessões", "name_en": "10-session pack", "kind": "pack", "remaining": 6}},
             {"id": "p2", "number": 31, "name": "João Carvalho", "phone": "913 222 111", "therapist_name": "Filipa Sousa", "next_at": "@0T10:00@", "plan": null},
             {"id": "p3", "number": 44, "name": "Rosa Fernandes", "phone": "961 000 222", "therapist_name": "Filipa Sousa", "next_at": "@0T11:30@", "plan": null},
             {"id": "i1", "number": 70, "name": "Escola Básica do Sol", "phone": "265 123 456", "therapist_name": null, "next_at": null, "plan": null, "kind": "institution", "members": 3},
             {"id": "p4", "number": 52, "name": "Tiago Martins", "phone": null, "therapist_name": "Ana Rocha", "next_at": "@0T14:00@", "plan": null},
             {"id": "p5", "number": 60, "name": "Inês Lopes", "phone": "934 555 666", "therapist_name": "Filipa Sousa", "next_at": "@0T16:00@", "plan": {"name_pt": "Mensalidade", "name_en": "Monthly plan", "kind": "monthly", "remaining": null}}]
            """#)
        case "/staff/t1/phones": return fill(#"[{"id": "s1", "name": "iPhone de Filipa", "code": "P4K-9TW", "expires_at": "@27T12:00@", "this_device": true}]"#)
        case "/status": return Data(#"{"setup_needed": false, "clinic": "Clínica", "version": "0.25.0"}"#.utf8)
        default:
            if p == "/recordings/unlinked" {
                return fill(#"{"recordings": [{"id": "q1", "status": "ready", "seconds": 1260, "template": "blank", "error": null, "note_id": null, "created_by_name": "Filipa Sousa", "created_at": "@0T08:40@"}]}"#)
            }
            if p.hasSuffix("/recordings") {
                return fill(#"{"recordings": [{"id": "r1", "status": "ready", "seconds": 1820, "template": "lowback", "error": null, "note_id": null, "created_by_name": "Filipa Sousa", "created_at": "@-1T10:50@"}], "speech": null}"#)
            }
            if p.hasPrefix("/patients/") { return fill(patientFile) }
            if p.hasPrefix("/recordings/") {
                return Data(#"{"id": "r1", "template": "lowback", "report": "Refere menos dor ao levantar-se da cadeira. Fez marcha com andarilho no corredor e subiu 8 degraus com apoio.", "plan": "Manter fortalecimento e treino de escadas; reavaliar na próxima visita.", "values": {"pain": 4, "slr": "Negativo"}}"#.utf8)
            }
            return Data("{}".utf8)
        }
    }

    private static let patientFile = #"""
        {"view": "full",
         "patient": {"id": "p3", "number": 44, "name": "Rosa Fernandes", "birth_date": "1952-04-18", "phone": "961 000 222", "email": "rosa.f@exemplo.pt",
                     "address": "Rua das Flores 12, 2.º Esq., Lisboa", "guardian_name": null, "guardian_phone": null, "therapist_name": "Filipa Sousa",
                     "admin_note": "Tocar à campainha duas vezes."},
         "consents": [{"id": "c1", "kind": "treatment", "granted": true, "state": "valid"}, {"id": "c2", "kind": "data", "granted": true, "state": "valid"}],
         "appointments": [{"id": "f1", "kind": "home", "starts_at": "@0T11:30@", "ends_at": "@0T12:30@", "status": "booked", "therapist_name": "Filipa Sousa"},
                          {"id": "f2", "kind": "home", "starts_at": "@2T11:30@", "ends_at": "@2T12:30@", "status": "booked", "therapist_name": "Filipa Sousa"},
                          {"id": "f0", "kind": "home", "starts_at": "@-5T11:30@", "ends_at": "@-5T12:30@", "status": "done", "therapist_name": "Filipa Sousa"}],
         "prescriptions": [{"id": "rx1", "doctor": "Dr. Nuno Alves", "specialty": "Ortopedia", "valid_until": "2027-01-31", "sessions_total": 10, "remaining": 2}],
         "anamnesis": {"main_complaint": "Dor lombar com irradiação para a perna direita depois de uma queda em casa.", "history": "", "medication": "Paracetamol 1 g se necessário",
                       "medical_history": "Osteoporose", "goals": "Voltar a subir as escadas do prédio sem ajuda.", "regions": [], "red_flags": ["Queda recente"]},
         "notes": [{"id": "n2", "appointment_id": null, "template": "lowback", "blocks": [{"type": "slider", "key": "pain", "label": "Dor (0–10)", "value": 5, "min": 0, "max": 10}],
                    "text": "Mais confiante na marcha com andarilho. Subiu 6 degraus com apoio no corrimão.", "created_at": "@-5T12:40@", "created_by": "t1", "created_by_name": "Filipa Sousa",
                    "signed_at": "@-5T12:45@", "signed_by_name": "Filipa Sousa"}],
         "tests": [{"id": "t1", "test_code": "odi", "score": 38, "max_score": 100, "taken_on": "2026-11-20"}],
         "plans": [{"id": "pl1", "kind": "pack", "name_pt": "Pacote 10 domicílios", "name_en": "10 home visits", "status": "active", "sessions": 10, "remaining": 4, "used_month": 3}]}
        """#
}
