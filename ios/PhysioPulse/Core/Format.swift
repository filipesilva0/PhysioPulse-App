import Foundation

/// Server times (Postgres JSON, e.g. "2026-12-03T10:00:00.123456+00:00") and dates ("2026-12-03").
enum Dates {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func parse(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        if s.count == 10 { return day.date(from: s) }
        // Drop fractions of a second (ISO8601DateFormatter only takes some lengths), and "Z"/"+00" without minutes.
        var t = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        if t.range(of: #"[+-]\d\d$"#, options: .regularExpression) != nil { t += ":00" }
        return iso.date(from: t)
    }
    /// For the server: a moment as ISO 8601 (UTC).
    static func iso(_ d: Date) -> String { iso.string(from: d) }
    static func startOfDay(_ d: Date) -> Date { Calendar.current.startOfDay(for: d) }
    static func addDays(_ d: Date, _ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: d) ?? d }
}

enum Fmt {
    private static func make(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Prefs.shared.lang.locale
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    /// 10:30
    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "pt_PT"); f.dateFormat = "HH:mm"; return f.string(from: d)
    }
    /// "Hoje", "Amanhã", "Ontem", else "quinta, 4 dez."
    static func relDay(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return L("Hoje", "Today") }
        if cal.isDateInTomorrow(d) { return L("Amanhã", "Tomorrow") }
        if cal.isDateInYesterday(d) { return L("Ontem", "Yesterday") }
        return cap(make("EEEEdMMM").string(from: d))
    }
    /// "Quinta-feira, 3 de dezembro"
    static func longDay(_ d: Date) -> String { cap(make("EEEEdMMMM").string(from: d)) }
    /// "3 dez. 2026"
    static func date(_ d: Date) -> String { make("dMMMy").string(from: d) }
    /// "3 dez."
    static func shortDate(_ d: Date) -> String { make("dMMM").string(from: d) }
    /// "Hoje, 10:30" / "Sexta, 4 dez., 10:30"
    static func when(_ d: Date) -> String { "\(relDay(d)), \(time(d))" }
    static func num(_ x: Double) -> String {
        x.rounded() == x ? String(Int(x)) : String(format: "%.1f", x).replacingOccurrences(of: ".", with: Prefs.shared.lang == .pt ? "," : ".")
    }
    static func number(_ n: Int) -> String { String(format: "%04d", n) }
    static func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
    static func age(_ birth: String?) -> Int? {
        guard let b = Dates.parse(birth) else { return nil }
        return Calendar.current.dateComponents([.year], from: b, to: Date()).year
    }
    static func minutes(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : "\(Int((Double(seconds) / 60).rounded())) min"
    }
    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

/// Labels shared by the screens (same words as the desktop app).
enum Labels {
    static func kind(_ k: String) -> String {
        switch k {
        case "session": return L("Sessão", "Session")
        case "assessment": return L("Avaliação", "Assessment")
        case "class": return L("Aula de grupo", "Group class")
        case "home": return L("Domicílio", "Home visit")
        case "block": return L("Bloqueio", "Blocked time")
        default: return k
        }
    }
    static func status(_ s: String) -> String {
        switch s {
        case "booked": return L("Marcada", "Booked")
        case "done": return L("Realizada", "Done")
        case "no_show": return L("Faltou", "No-show")
        case "cancelled": return L("Cancelada", "Cancelled")
        default: return s
        }
    }
    static func role(_ r: String) -> String {
        switch r {
        case "owner": return L("Proprietário", "Owner")
        case "therapist": return L("Fisioterapeuta", "Therapist")
        case "reception": return L("Receção", "Reception")
        default: return r
        }
    }
    static func consent(_ k: String) -> String {
        switch k {
        case "treatment": return L("Tratamento", "Treatment")
        case "data": return L("Dados pessoais (RGPD)", "Personal data (GDPR)")
        case "media": return L("Fotografias e vídeos", "Photos and videos")
        case "marketing": return L("Comunicações da clínica", "News from the clinic")
        case "guardian": return L("Representante legal", "Legal representative")
        case "invasive": return L("Técnicas invasivas", "Invasive techniques")
        default: return k
        }
    }
    static func consentState(_ c: ConsentRow) -> String {
        switch c.state {
        case "valid": return c.granted ? L("Assinado", "Signed") : L("Recusado", "Refused")
        case "expired": return L("Expirado", "Expired")
        case "revoked": return L("Retirado", "Withdrawn")
        default: return L("Recusado", "Refused")
        }
    }
    static func test(_ code: String) -> String {
        let names: [String: (String, String)] = [
            "nprs": ("Escala numérica da dor", "Numeric pain rating"), "ndi": ("Neck Disability Index", "Neck Disability Index"),
            "odi": ("Oswestry Disability Index", "Oswestry Disability Index"), "quickdash": ("QuickDASH", "QuickDASH"),
            "spadi": ("SPADI", "SPADI"), "lefs": ("LEFS", "LEFS"), "koos": ("KOOS", "KOOS"),
            "psfs": ("Escala funcional específica (PSFS)", "Patient-Specific Functional Scale"),
        ]
        if let n = names[code.lowercased()] { return L(n.0, n.1) }
        return code.uppercased()
    }
}

extension String {
    /// "extension_lag" → "extensionLag" (the decoder turns the AI draft's keys into this form).
    var camelCased: String {
        let parts = split(separator: "_")
        guard let first = parts.first else { return self }
        return String(first) + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
