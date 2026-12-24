import Foundation

/// The red, yellow and green buttons.
public enum WindowButton: String, Sendable { case close = "Close window", minimise = "Minimise window", full = "Full screen" }

public enum Instant: Equatable, Sendable {
    case open(String), key(String), scroll(Int), volume(Int), mute, type(String)
    case window(WindowButton)
    /// Quits an app after asking. Nil means the one in front.
    case quit(String?)
}

/// Requests simple enough that no model is needed.
public enum Rules {
    static let phrases: [String: Instant] = [
        "scroll down": .scroll(-1), "scroll up": .scroll(1), "page down": .scroll(-2), "page up": .scroll(2),
        "volume up": .volume(10), "turn it up": .volume(10), "louder": .volume(10),
        "volume down": .volume(-10), "turn it down": .volume(-10), "quieter": .volume(-10),
        "mute": .mute, "go back": .key("cmd+["), "back": .key("cmd+["), "go forward": .key("cmd+]"),
        "new tab": .key("cmd+t"), "open a new tab": .key("cmd+t"), "new window": .key("cmd+n"),
        "copy": .key("cmd+c"), "copy that": .key("cmd+c"), "paste": .key("cmd+v"), "undo": .key("cmd+z"),
        "undo that": .key("cmd+z"), "redo": .key("cmd+shift+z"), "select all": .key("cmd+a"),
        "close tab": .key("cmd+w"),
        "close this tab": .key("cmd+w"), "refresh": .key("cmd+r"), "reload": .key("cmd+r"),
        "reload the page": .key("cmd+r"), "save": .key("cmd+s"),
    ]

    static func tidy(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
        for p in ["please ", "can you ", "could you ", "hey haskap ", "haskap "] where t.lowercased().hasPrefix(p) {
            t = String(t.dropFirst(p.count))
        }
        if t.lowercased().hasSuffix(" please") { t = String(t.dropLast(7)) }
        return t.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ",")))
    }

    /// Matches only when the whole sentence is the command. `app` returns an installed app's real name.
    public static func instant(_ request: String, app: (String) -> String?) -> Instant? {
        let t = tidy(request), low = t.lowercased()
        if let hit = phrases[low] { return hit }
        func fits(_ p: String) -> Bool { low.range(of: "^(\(p))$", options: .regularExpression) != nil }
        let press = #"((click|press|tap|hit)( on)? )?(the )?"#
        if fits(#"close (the |this |that |my )?(current )?window"#) || fits(press + "(red|close|x) (button|circle|dot)") { return .window(.close) }
        if fits(#"minimi[sz]e( (the |this |that |my )?(current )?(window|app))?"#) || fits(press + "(yellow|orange|minimi[sz]e) (button|circle|dot)") { return .window(.minimise) }
        if fits(#"((make|go|enter|exit|leave|turn on|turn off) )?(this |it )?full ?screen|maximi[sz]e( (the |this |my )?window)?"#) || fits(press + "(green|full ?screen|maximi[sz]e) (button|circle|dot)") { return .window(.full) }
        if fits("(close|quit|exit) (the |this |that )?(current )?(app|application|program)|quit") { return .quit(nil) }
        for p in ["quit ", "close ", "exit "] where low.hasPrefix(p) {
            var name = String(t.dropFirst(p.count))
            if name.lowercased().hasSuffix(" app") { name = String(name.dropLast(4)) }
            if let real = app(name) { return .quit(real) }
        }
        // "click on menu bar minecraft" and "press Notes in the Dock" both mean an app's icon.
        let place = #"\b(in|on|from|at)?\s*(the|my)?\s*\b(dock|menu ?bar|task ?bar)\b"#
        if low.range(of: place, options: .regularExpression) != nil {
            let name = t.replacingOccurrences(of: place, with: " ", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"^\s*(click|press|tap|open|launch|switch to|go to|select|show)\b(\s+on\b)?(\s+the\b)?|\b(icon|app)\b"#, with: " ", options: [.regularExpression, .caseInsensitive])
                .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
            if !name.isEmpty, let real = app(name) { return .open(real) }
        }
        for p in ["open ", "launch ", "switch to ", "go to ", "go back to ", "show me ", "show ", "bring up "] where low.hasPrefix(p) {
            var name = String(t.dropFirst(p.count))
            if name.lowercased().hasPrefix("the ") { name = String(name.dropFirst(4)) }
            if name.lowercased().hasSuffix(" app") { name = String(name.dropLast(4)) }
            if let real = app(name) { return .open(real) }
        }
        if low.hasPrefix("type ") {
            let body = String(t.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
            if !body.isEmpty { return .type(body) }
        }
        return nil
    }

    static let starters: Set<String> = ["open", "launch", "switch", "go", "click", "press", "type", "scroll", "make",
        "create", "rename", "search", "find", "close", "select", "copy", "paste", "save", "add", "star", "archive",
        "delete", "send", "reply", "summarize", "write", "new", "undo", "start", "quit", "minimize", "minimise", "maximize", "maximise", "turn", "print", "share"]
    static let wordy: Set<String> = ["type", "write", "reply", "send", "add", "summarize"]

    /// Splits "open Notes, make a new note and type milk" into single goals.
    /// Returns the request whole if any part doesn't clearly start a new action.
    public static func split(_ request: String) -> [String] {
        let whole = tidy(request)
        let strong = whole.replacingOccurrences(of: #"\s*(,\s*and then|,\s*then|;|\band then\b|\bthen\b)\s*"#,
                                                with: "\u{1}", options: [.regularExpression, .caseInsensitive])
        var parts: [String] = []
        for piece in strong.components(separatedBy: "\u{1}") {
            var current = ""
            let soft = piece.replacingOccurrences(of: #"\s*(,\s*and\b|,|\band\b)\s*"#, with: "\u{2}$1\u{2}",
                                                  options: [.regularExpression, .caseInsensitive])
            let bits = soft.components(separatedBy: "\u{2}")
            var i = 0
            while i < bits.count {
                if i == 0 { current = bits[0]; i += 1; continue }
                let joiner = bits[i], next = i + 1 < bits.count ? bits[i + 1] : ""
                // Words being dictated may contain "and", so only "then" ends them.
                if starts(next), !wordy.contains(first(current)) { parts.append(current); current = next }
                else { current += (joiner.hasPrefix(",") ? "" : " ") + joiner + " " + next }
                i += 2
            }
            parts.append(current)
        }
        parts = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.count > 1 && parts.allSatisfy(starts) ? parts : [whole]
    }

    static func first(_ s: String) -> String { String(s.lowercased().split(separator: " ").first ?? "") }
    static func starts(_ s: String) -> Bool { starters.contains(first(s)) }

    /// True when the request carries words to write, so one click can't finish it.
    public static func needsWriting(_ s: String) -> Bool {
        s.range(of: #"\b(that|saying|says|called|named|titled|type|write(?!\s+(a|an|the)\s+(new\s+)?\w+\W*$)|summari[sz]e|rename|tell)\b|["“]"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }
}
