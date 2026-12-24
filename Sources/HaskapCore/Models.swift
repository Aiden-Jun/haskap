import CoreGraphics
import Foundation

public enum Role: String, Sendable {
    case button, link, field, area, checkbox, menuItem, row, tab, popup, text, slider, spot, other
    public var isText: Bool { self == .field || self == .area }
}

public struct Element: Equatable, Sendable {
    public var id: Int
    public var role: Role
    public var label: String
    public var value: String?
    public var row: String?
    public var frame: CGRect
    public var inMenu: Bool
    public var focused: Bool
    /// Set when the control is outside the front window: the app or area it's in, and that app's identifier.
    public var place: String?
    public var bundle: String?

    public init(id: Int, role: Role, label: String, value: String? = nil, row: String? = nil,
                frame: CGRect = .zero, inMenu: Bool = false, focused: Bool = false) {
        self.id = id; self.role = role; self.label = label; self.value = value; self.row = row
        self.frame = frame; self.inMenu = inMenu; self.focused = focused
    }

    public var isNamed: Bool { !label.isEmpty }

    /// How the models and the person see this control.
    public var described: String {
        var s = isNamed ? label : "unlabelled \(role.rawValue)"
        if role.isText {
            let v = (value ?? "").replacingOccurrences(of: "\n", with: " ")
            s += v.isEmpty ? " (empty)" : " (\(v.prefix(40)))"
        }
        if let row, row != label { s += ", row: \(row)" }
        if let place { s += ", in \(place)" }
        return s
    }
}

public struct Snapshot: Sendable {
    public var app: String
    public var bundle: String
    public var window: String
    public var elements: [Element]
    public var text: String

    public init(app: String, bundle: String = "", window: String, elements: [Element], text: String = "") {
        self.app = app; self.bundle = bundle; self.window = window; self.elements = elements; self.text = text
    }

    /// Changes whenever anything a person could notice changes.
    public var signature: Int {
        var h = Hasher()
        h.combine(app); h.combine(window); h.combine(text)
        for e in elements { h.combine(e.role); h.combine(e.label); h.combine(e.value); h.combine(e.row); h.combine(e.focused) }
        return h.finalize()
    }
}

public enum Verb: String, CaseIterable, Sendable {
    case open, click, type, key, scroll, wait, read, ask, finish
}

public struct Step: Equatable, Sendable {
    public var verb: Verb
    public var target: String
    public var text: String
    public init(_ verb: Verb, _ target: String = "", _ text: String = "") {
        self.verb = verb; self.target = target; self.text = text
    }
}

public enum Limits {
    public static let confident = 0.60
    public static let hard = 0.50
    /// One-click requests scored 0.90 and up in testing, longer ones 0.80 and below.
    public static let oneClick = 0.85
    /// Clear picks outside the front window score a little lower.
    public static let oneClickElsewhere = 0.80
    public static let absent = 0.75
    public static let elsewhere = 0.15
    public static let spot = 0.70
    public static let shortlist = 24
    public static let options = 60
    public static let actions = 25
    public static let seconds = 180.0
    public static let iconsPerRound = 6
}

public struct Stopped: Error, Equatable {
    public let why: String
    public init(_ why: String) { self.why = why }
}
