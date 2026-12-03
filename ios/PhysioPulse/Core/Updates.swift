import Foundation

/// "Procurar atualizações" on the iPhone.
///
/// An app installed from Xcode with a free Apple account can't replace itself (iOS only lets the App Store,
/// TestFlight or a paid developer account install apps). So the iPhone checks what's new, and the Mac installs
/// it: `ios/Atualizar iPhone.command` (or the weekly automatic run) pulls the latest version, builds it and puts it
/// on the iPhone over the cable or Wi-Fi, which also renews the 7 days a free account gives.
///
/// The check reads one public file from GitHub (`ios/version.json` on main). No patient data, no account.
enum Updates {
    static let source = URL(string: "https://raw.githubusercontent.com/filipesilva0/PhysioPulse-App/main/ios/version.json")!

    struct Latest: Decodable {
        var version: String
        var date: String?
        var notesPt: String?
        var notesEn: String?
        var notes: String { (Prefs.shared.lang == .en ? notesEn : notesPt) ?? "" }
    }

    static var installed: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }

    static func latest() async throws -> Latest {
        var req = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("PhysioPulse-iPhone", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession(configuration: .ephemeral).data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.offline }
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(Latest.self, from: data)
    }

    /// 1.2.0 < 1.10.0
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// When this install stops opening (the provisioning profile Xcode put in the app: 7 days on a free account).
    static let expires: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url),
              let text = String(data: raw, encoding: .isoLatin1),
              let a = text.range(of: "<?xml"), let b = text.range(of: "</plist>") else { return nil }
        let xml = Data(text[a.lowerBound..<b.upperBound].utf8)
        let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        return plist?["ExpirationDate"] as? Date
    }()
}
