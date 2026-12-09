import Foundation

// Server shapes (same as src/lib/data.ts on the desktop). The decoder turns snake_case keys into camelCase.
// Only the fields the iPhone uses are listed; anything else the server sends is ignored.

struct Me: Codable, Equatable {
    var id: String
    var email: String
    var name: String
    var role: String
    var aiEnabled: Bool?

    var isOwner: Bool { role == "owner" }
    var isClinical: Bool { role == "owner" || role == "therapist" }
    /// Recording a session: the owner, or a therapist whose AI switch is on (the server checks it again).
    var canRecord: Bool { role == "owner" || (role == "therapist" && aiEnabled == true) }
    var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
}

struct ServerStatus: Decodable {
    var setupNeeded: Bool
    var clinic: String?
    var version: String?
}

struct Attendee: Decodable, Hashable {
    var patientId: String
    var name: String
    var attended: Bool?
}

struct Appointment: Decodable, Identifiable, Hashable {
    var id: String
    var kind: String
    var startsAt: String
    var endsAt: String
    var status: String
    var therapistId: String?
    var therapistName: String?
    var patientId: String?
    var patientName: String?
    var patientNumber: Int?
    var title: String?
    var address: String?
    var travelMinutes: Int?
    var capacity: Int?
    var adminNote: String?
    var attendees: [Attendee]?

    var start: Date { Dates.parse(startsAt) ?? .distantPast }
    var end: Date { Dates.parse(endsAt) ?? .distantPast }
    var hasPatient: Bool { patientId != nil && kind != "class" && kind != "block" }
    /// Done or missed can be marked from 15 minutes before the start (the server refuses earlier).
    var canClose: Bool { start.addingTimeInterval(-15 * 60) <= Date() }
    var displayTitle: String {
        switch kind {
        case "block": return (title?.isEmpty == false ? title! : L("Bloqueado", "Blocked"))
        case "class": return (title?.isEmpty == false ? title! : L("Aula de grupo", "Group class"))
        default: return patientName ?? (title ?? "—")
        }
    }
}

struct PendingDevice: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var code: String
    var kind: String?
    var requestedByName: String?
}

struct Alerts: Decodable {
    var devices: [PendingDevice]?
}

struct ListPlan: Decodable, Hashable {
    var namePt: String
    var nameEn: String
    var kind: String
    var remaining: Int?
}

struct PatientRow: Decodable, Identifiable, Hashable {
    var id: String
    var number: Int
    var name: String
    var phone: String?
    var therapistName: String?
    var nextAt: String?
    var plan: ListPlan?
    /// Institutions (server 0.28): a school or care home that sends several children.
    var kind: String?
    var institutionName: String?
    var members: Int?
    var isInstitution: Bool { kind == "institution" }
}

/// A child's institution, as the file names it.
struct InstitutionRef: Decodable, Hashable {
    var id: String
    var name: String
}

/// A child on an institution's file.
struct Member: Decodable, Identifiable, Hashable {
    var id: String
    var number: Int
    var name: String
    var birthDate: String?
    var active: Bool
    var billToInstitution: Bool
    var therapistName: String?
    var nextAt: String?
}

struct PatientRec: Decodable {
    var id: String
    var number: Int
    var name: String
    var birthDate: String?
    var phone: String?
    var email: String?
    var address: String?
    var guardianName: String?
    var guardianPhone: String?
    var therapistName: String?
    var adminNote: String?
    var kind: String?
}

struct ConsentRow: Decodable, Identifiable {
    var id: String
    var kind: String
    var granted: Bool
    var state: String
}

struct FileAppt: Decodable, Identifiable {
    var id: String
    var kind: String
    var startsAt: String
    var endsAt: String
    var status: String
    var therapistName: String?
    var start: Date { Dates.parse(startsAt) ?? .distantPast }
}

struct Prescription: Decodable, Identifiable {
    var id: String
    var doctor: String
    var specialty: String
    var validUntil: String?
    var sessionsTotal: Int
    var remaining: Int
}

struct Region: Decodable, Hashable {
    var region: String
    var symptoms: [String]
    var notes: String
}

struct Anamnesis: Decodable {
    var mainComplaint: String
    var history: String
    var medication: String
    var medicalHistory: String
    var goals: String
    var regions: [Region]?
    var redFlags: [String]
}

struct TestResult: Decodable, Identifiable {
    var id: String
    var testCode: String
    var score: Double
    var maxScore: Double?
    var takenOn: String
}

struct Plan: Decodable, Identifiable {
    var id: String
    var kind: String
    var namePt: String
    var nameEn: String
    var status: String
    var sessions: Int?
    var remaining: Int?
    var usedMonth: Int?
    var name: String { Prefs.shared.lang == .en ? nameEn : namePt }
}

struct Note: Decodable, Identifiable, Hashable {
    var id: String
    var appointmentId: String?
    var template: String
    var blocks: [Block]
    var text: String
    var createdAt: String
    var createdBy: String?
    var createdByName: String?
    var signedAt: String?
    var signedByName: String?
}

struct PatientFile: Decodable {
    var view: String
    var patient: PatientRec
    var consents: [ConsentRow]
    var appointments: [FileAppt]
    var prescriptions: [Prescription]
    var anamnesis: Anamnesis?
    var notes: [Note]?
    var tests: [TestResult]?
    var plans: [Plan]?
    var institution: InstitutionRef?
    var members: [Member]?
    var isFull: Bool { view == "full" }
    var isInstitution: Bool { patient.kind == "institution" }
}

/// A session recording of one patient (no content, only its state).
struct RecordingRow: Decodable, Identifiable {
    var id: String
    var status: String
    var seconds: Int?
    var template: String?
    var error: String?
    var noteId: String?
    var createdByName: String?
    var createdAt: String
}

/// A ready recording's AI draft: the report, the plan and the values it found for the template's blocks.
struct RecordingDraft: Decodable {
    var id: String
    var template: String?
    var report: String?
    var plan: String?
    var values: [String: JSONValue]?
}

/// The person's phone sessions (this one is `thisDevice`).
struct PhoneSession: Decodable, Identifiable {
    var id: String
    var name: String
    var code: String
    var expiresAt: String
    var thisDevice: Bool
}

/// Any JSON value (for the AI draft's values, which can be numbers, text or lists).
enum JSONValue: Decodable, Hashable {
    case number(Double), string(String), array([JSONValue]), bool(Bool), null, other

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .other }
    }
}

// ───────── note blocks (the template's measures) ─────────

/// One measure in a note: a scale, a choice, a checklist or a short text. Same JSON as the desktop.
struct Block: Decodable, Hashable, Identifiable {
    var type: String
    var key: String
    var label: String
    var min: Double = 0
    var max: Double = 10
    var step: Double?
    var unit: String?
    var options: [String] = []
    /// slider: nil = not measured this session (left out of the signed note).
    var number: Double?
    var choice: String = ""
    var checked: [String] = []
    var text: String = ""

    var id: String { key }

    enum CodingKeys: String, CodingKey { case type, key, label, min, max, step, unit, options, value }

    init(slider key: String, _ label: String, min: Double, max: Double, step: Double? = nil, unit: String? = nil) {
        type = "slider"; self.key = key; self.label = label; self.min = min; self.max = max; self.step = step; self.unit = unit
    }
    init(choice key: String, _ label: String, _ options: [String]) {
        type = "choice"; self.key = key; self.label = label; self.options = options
    }
    init(checklist key: String, _ label: String, _ options: [String]) {
        type = "checklist"; self.key = key; self.label = label; self.options = options
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        key = try c.decode(String.self, forKey: .key)
        label = (try? c.decode(String.self, forKey: .label)) ?? key
        min = (try? c.decode(Double.self, forKey: .min)) ?? 0
        max = (try? c.decode(Double.self, forKey: .max)) ?? 10
        step = try? c.decode(Double.self, forKey: .step)
        unit = try? c.decode(String.self, forKey: .unit)
        options = (try? c.decode([String].self, forKey: .options)) ?? []
        switch type {
        case "slider": number = try? c.decode(Double.self, forKey: .value)
        case "checklist": checked = (try? c.decode([String].self, forKey: .value)) ?? []
        case "choice": choice = (try? c.decode(String.self, forKey: .value)) ?? ""
        default: text = (try? c.decode(String.self, forKey: .value)) ?? ""
        }
    }

    /// The JSON the server stores.
    var json: [String: Any] {
        var o: [String: Any] = ["type": type, "key": key, "label": label]
        switch type {
        case "slider":
            o["min"] = min; o["max"] = max
            if let step { o["step"] = step }
            if let unit { o["unit"] = unit }
            o["value"] = number.map { $0 as Any } ?? NSNull()
        case "choice": o["options"] = options; o["value"] = choice
        case "checklist": o["options"] = options; o["value"] = checked
        default: o["value"] = text
        }
        return o
    }

    /// Short text for a list of notes ("Dor 4 · Mobilização articular").
    var summary: String {
        switch type {
        case "slider":
            guard let number else { return "" }
            let shortLabel = label.replacingOccurrences(of: #" \(.*\)$"#, with: "", options: .regularExpression)
            return "\(shortLabel) \(Fmt.num(number))\(unit ?? "")"
        case "checklist": return checked.joined(separator: ", ")
        case "choice": return choice.isEmpty ? "" : "\(label): \(choice)"
        default: return text.isEmpty ? "" : "\(label): \(text)"
        }
    }

    /// Puts a value from a recording's AI draft in, if it fits this block.
    mutating func apply(_ v: JSONValue) {
        switch (type, v) {
        case ("slider", .number(let n)): number = n
        case ("choice", .string(let s)): choice = s
        case ("checklist", .array(let a)): checked = a.compactMap { if case .string(let s) = $0 { return s } else { return nil } }
        case ("text", .string(let s)): text = s
        default: break
        }
    }
}

/// Progress-note templates (copied from NOTE_TEMPLATES in src/lib/data.ts; keep the two in step).
enum NoteTemplates {
    struct Template: Identifiable, Hashable { var id: String; var pt: String; var en: String; var name: String { L(pt, en) } }
    static let all: [Template] = [
        .init(id: "blank", pt: "Livre", en: "Blank"),
        .init(id: "neck", pt: "Cervicalgia", en: "Neck pain"),
        .init(id: "lowback", pt: "Lombalgia", en: "Low back pain"),
        .init(id: "acl", pt: "LCA pós-operatório", en: "ACL post-op"),
    ]
    static func name(_ id: String) -> String { all.first { $0.id == id }?.name ?? id }

    static func blocks(_ id: String) -> [Block] {
        let techniques = Block(checklist: "techniques", L("Técnicas usadas", "Techniques used"), [
            L("Mobilização articular", "Joint mobilisation"), L("Tecido mole", "Soft tissue"), L("Exercício terapêutico", "Therapeutic exercise"),
            L("Educação", "Education"), "Taping", L("Agulhamento seco", "Dry needling"),
        ])
        let pain = Block(slider: "pain", L("Dor (0–10)", "Pain (0–10)"), min: 0, max: 10)
        switch id {
        case "neck":
            return [pain, Block(slider: "rotation", L("Rotação cervical", "Neck rotation"), min: 0, max: 90, step: 5, unit: "°"),
                    Block(slider: "function", L("Função (0–10)", "Function (0–10)"), min: 0, max: 10), techniques]
        case "lowback":
            return [pain, Block(slider: "flexion", L("Flexão lombar (dedos-chão, cm)", "Lumbar flexion (fingers to floor, cm)"), min: 0, max: 60, unit: " cm"),
                    Block(choice: "slr", L("Lasègue", "Straight leg raise"), [L("Negativo", "Negative"), L("Positivo à direita", "Positive right"), L("Positivo à esquerda", "Positive left")]),
                    techniques]
        case "acl":
            return [pain, Block(slider: "flexion", L("Flexão do joelho", "Knee flexion"), min: 0, max: 150, step: 5, unit: "°"),
                    Block(slider: "extension_lag", L("Défice de extensão", "Extension lag"), min: 0, max: 30, unit: "°"),
                    Block(choice: "swelling", L("Edema", "Swelling"), [L("Nenhum", "None"), L("Ligeiro", "Mild"), L("Moderado", "Moderate")]),
                    techniques]
        default: return []
        }
    }
}
