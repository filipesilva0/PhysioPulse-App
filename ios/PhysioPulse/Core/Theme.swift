import SwiftUI
import UIKit

/// Owner, 8 Dec 2026: "everything has to be concordant, all apps and the website": the Mac's Foco green accent and
/// neutral graphite dark mode, the same as the Mac app and the website.
/// The iPhone app's look (owner's reference screens, 8 Dec 2026): a soft, muted sage green on a warm off-white page,
/// rounded filled fields with a leading symbol, one pill-shaped primary button per screen, the centred logo, and
/// grouped lists with symbols, trailing values and chevrons. Every colour has a light and a dark variant, and the
/// text colours on them keep at least 4.5:1 contrast (7:1 for body text). See claude/DESIGN.md › iPhone.
enum Theme {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    /// The accent, Foco green (buttons, links, selected tab, symbols). Same values as AccentColor in the asset catalog.
    static let accent = dynamic(0x1E7F4E, 0x4FD18B)
    /// Text on the accent fill.
    static let onAccent = dynamic(0xFFFFFF, 0x06210F)
    /// Headings on the page: a deep green-black rather than pure black.
    static let ink = dynamic(0x26342A, 0xECECEC)
    /// The page behind grouped lists and the sign-in screens.
    static let page = dynamic(0xF6F5F0, 0x1E1E1F)
    /// Rows of grouped lists (and cards) on the page.
    static let card = dynamic(0xFFFFFF, 0x2A2A2C)
    /// Filled text fields.
    static let field = dynamic(0xE2E8DF, 0x323234)
    /// Leading symbols inside fields and list rows that aren't the accent.
    static let muted = dynamic(0x5A6B5E, 0xB4B4B8)
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension View {
    /// The warm page colour behind a List or Form (rows use `Theme.card` through `.listRowBackground`).
    func pageBackground() -> some View {
        scrollContentBackground(.hidden).background(Theme.page.ignoresSafeArea())
    }
}

/// The one primary action of a screen: a full-width pill. It reacts as soon as a finger lands (`isPressed`),
/// shows a spinner while working, and is at least 52 pt tall.
struct PillButtonStyle: ButtonStyle {
    var busy = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            configuration.label.opacity(busy ? 0 : 1)
            if busy { ProgressView().tint(Theme.onAccent) }
        }
        .font(.headline)
        .foregroundStyle(Theme.onAccent)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Capsule().fill(Theme.accent))
        .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
        .scaleEffect(configuration.isPressed ? 0.98 : 1)
        .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        .contentShape(Capsule())
    }
}

/// A rounded, filled text field with a leading symbol (and, for passwords, a trailing Show/Hide button).
struct IconField: View {
    let symbol: String
    let title: String
    @Binding var text: String
    var secure = false
    var content: UITextContentType?
    var keyboard: UIKeyboardType = .default
    var caps: TextInputAutocapitalization = .never
    var submit: SubmitLabel = .next
    var onSubmit: () -> Void = {}

    @State private var reveal = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(Theme.muted)
                .frame(width: 24)
                .accessibilityHidden(true)
            Group {
                if secure && !reveal {
                    SecureField(title, text: $text)
                } else {
                    TextField(title, text: $text)
                }
            }
            .textContentType(content)
            .keyboardType(keyboard)
            .textInputAutocapitalization(caps)
            .autocorrectionDisabled()
            .submitLabel(submit)
            .onSubmit(onSubmit)
            if secure {
                Button {
                    reveal.toggle()
                } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye")
                        .foregroundStyle(Theme.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(reveal ? L("Ocultar palavra-passe", "Hide Password") : L("Mostrar palavra-passe", "Show Password"))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, secure ? 4 : 16)
        .frame(minHeight: 52)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.field))
    }
}

/// The PhysioPulse mark (the hand on a pulse line), tinted with the accent.
struct BrandMark: View {
    var height: CGFloat = 40

    var body: some View {
        Image("Logo")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .foregroundStyle(Theme.accent)
            .accessibilityLabel(Text(verbatim: "PhysioPulse"))
    }
}

/// A circle with someone's initials (Settings header, lock screen).
struct InitialsAvatar: View {
    let name: String
    var size: CGFloat = 56

    private var initials: String {
        let parts = name.split(separator: " ").filter { !$0.isEmpty }
        let letters = [parts.first, parts.count > 1 ? parts.last : nil].compactMap { $0?.first }
        return String(letters).uppercased()
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.onAccent)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.accent))
            .accessibilityHidden(true)
    }
}
