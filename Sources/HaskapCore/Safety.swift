import Foundation

public enum Verdict: Equatable { case allow, confirm(String), refuse(String) }

/// Plain code between every decision and every action. No model can skip it.
public enum Safety {
    static let risky = #"\b(send|post|publish|tweet|submit|delete|trash|erase|remove|discard|empty|buy|purchase|pay|order|checkout|check out|subscribe|unsubscribe|transfer|donate|book|overwrite|replace|sign out|log out|logout|reset|format|uninstall|share|install|agree|accept|allow|authori[sz]e|confirm|don['’]t save)\b"#
    static let banned: Set<String> = ["com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.keychainaccess",
        "com.apple.Passwords", "com.1password.1password", "com.bitwarden.desktop", "com.apple.LocalAuthentication.UIAgent"]
    static let shells: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.apple.ScriptEditor2", "com.apple.Automator"]

    public static func offLimits(_ bundle: String) -> Bool { banned.contains(bundle) }

    static func has(_ s: String, _ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }

    public static func check(_ step: Step, on e: Element?, in snap: Snapshot, typed: String? = nil) -> Verdict {
        // Judge the app the control belongs to, which may not be the one in front.
        var snap = snap
        if let e, let b = e.bundle { snap.bundle = b; snap.app = e.place ?? snap.app }
        if step.verb != .open, banned.contains(snap.bundle) { return .refuse("I don't operate \(snap.app).") }
        switch step.verb {
        case .open, .scroll, .wait, .read, .ask, .finish: return .allow
        case .type:
            if shells.contains(snap.bundle) { return .refuse("I don't type commands into \(snap.app).") }
            let digits = step.text.replacingOccurrences(of: #"[ -]"#, with: "", options: .regularExpression)
            if has(digits, #"\d{13,19}"#) { return .refuse("I don't type card numbers.") }
            if has(e?.label ?? "", #"passw|passcode|\bpin\b|card number|cvv|cvc|security code"#) { return .refuse("I don't fill in passwords or card details.") }
            // A line break can submit a form or send a chat message.
            if step.text.contains("\n"), e?.role != .area { return .confirm("Type text with line breaks into \(e?.described ?? "this field")?") }
            return .allow
        case .key:
            let k = step.text.lowercased()
            if shells.contains(snap.bundle) { return .refuse("I don't press keys in \(snap.app).") }
            if has(k, "return|enter") {
                let f = snap.elements.first(where: \.focused)
                if let f, has(f.label, #"search|address|url|find"#) { return .allow }
                return .confirm("Press Return in \(snap.app)?" + said(typed))
            }
            if has(k, #"cmd.*(delete|backspace)"#) { return .confirm("Press \(step.text) in \(snap.app)?") }
            if has(k, #"cmd\+(shift\+|ctrl\+|alt\+)*q$"#) { return .confirm("Quit \(snap.app)?") }
            return .allow
        case .click:
            guard let e else { return .refuse("I couldn't find that control.") }
            if e.role == .spot || !e.isNamed { return .confirm("Click the marked spot in \(snap.app)? I can't read its name.") }
            // Opening a row or message whose title contains "order" isn't risky; its buttons are.
            if e.role == .row || e.role == .text || e.role.isText || e.role == .tab { return .allow }
            if has(e.label, risky) { return .confirm("Click “\(e.described)” in \(snap.app)?" + said(typed)) }
            return .allow
        }
    }

    static func said(_ t: String?) -> String { t.map { "\n“\($0.prefix(280))”" } ?? "" }

    /// An address, link or phone number that appears neither in the request nor on screen.
    public static func invented(_ text: String, known: String) -> String? {
        let k = known.lowercased(), kd = known.filter(\.isNumber)
        for p in [#"[\w.+-]+@[\w-]+\.[\w.]+"#, #"https?://\S+|www\.\S+"#] {
            if let r = text.range(of: p, options: .regularExpression), !k.contains(text[r].lowercased()) { return String(text[r]) }
        }
        if let r = text.range(of: #"\+?\d[\d ()-]{6,}\d"#, options: .regularExpression) {
            let d = text[r].filter(\.isNumber); if d.count >= 7, !kd.contains(d) { return String(text[r]) }
        }
        if let r = text.range(of: #"\[[A-Z][^\]]{2,40}\]"#, options: .regularExpression), !k.contains(text[r].lowercased()) { return String(text[r]) }
        return nil
    }
}
