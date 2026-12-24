import AppKit
import ApplicationServices
import HaskapCore

typealias AX = AXUIElement

extension AXUIElement {
    func get(_ a: String) -> AnyObject? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, a as CFString, &v) == .success ? v : nil
    }
    func string(_ a: String) -> String? { get(a) as? String }
    func element(_ a: String) -> AX? {
        guard let v = get(a), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    @discardableResult func set(_ a: String, _ v: AnyObject) -> Bool { AXUIElementSetAttributeValue(self, a as CFString, v) == .success }
    func canSet(_ a: String) -> Bool {
        var b = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, a as CFString, &b) == .success && b.boolValue
    }
    var actions: [String] {
        var n: CFArray?
        return AXUIElementCopyActionNames(self, &n) == .success ? (n as? [String] ?? []) : []
    }
    func many(_ names: [String]) -> [AnyObject?] {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, names as CFArray, AXCopyMultipleAttributeOptions(), &out) == .success,
              let list = out as? [AnyObject], list.count == names.count else { return names.map { _ in nil } }
        // Missing attributes come back as AXError values.
        return list.map { CFGetTypeID($0) == AXValueGetTypeID() && AXValueGetType($0 as! AXValue) == .axError ? nil : ($0 is NSNull ? nil : $0) }
    }
    var frame: CGRect? {
        let v = many([kAXPositionAttribute, kAXSizeAttribute]); return rect(v[0], v[1])
    }
    var pid: pid_t { var p: pid_t = 0; AXUIElementGetPid(self, &p); return p }
}

func rect(_ p: AnyObject?, _ s: AnyObject?) -> CGRect? {
    guard let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var o = CGPoint.zero, z = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
    return CGRect(origin: o, size: z)
}

/// The icons in the Dock, by name.
enum Dock {
    static func icons(apps: Bool = true) -> [(name: String, ax: AX)] {
        guard let d = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [] }
        let app = AXUIElementCreateApplication(d.processIdentifier); AXUIElementSetMessagingTimeout(app, 0.25)
        return (app.get(kAXChildrenAttribute) as? [AX] ?? []).flatMap { $0.get(kAXChildrenAttribute) as? [AX] ?? [] }
            .filter { ($0.string(kAXSubroleAttribute) == "AXApplicationDockItem") == apps }
            .compactMap { i in i.string(kAXTitleAttribute).map { ($0, i) } }
    }
}

/// Reads one app's front window. Runs off the main thread, within a strict time limit.
final class WindowReader: @unchecked Sendable {
    struct Read { var snap: Snapshot; var handles: [Int: AX]; var window: CGRect; var visited: Int; var ms: Double; var web: Bool }
    static let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                        kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute, kAXChildrenAttribute, kAXHelpAttribute,
                        kAXPlaceholderValueAttribute, kAXFocusedAttribute, "AXVisibleRows"]
    private let queue = DispatchQueue(label: "haskap.ax", qos: .userInitiated)
    private var nextID = 1
    private var woken = Set<pid_t>()

    func read(_ app: NSRunningApplication, budget: Double = 0.3, at: CGRect? = nil) async -> Read {
        let pid = app.processIdentifier, name = app.localizedName ?? "App", bundle = app.bundleIdentifier ?? ""
        return await withCheckedContinuation { c in queue.async { c.resume(returning: self.readNow(pid, name, bundle, budget, at)) } }
    }

    private func readNow(_ pid: pid_t, _ name: String, _ bundle: String, _ budget: Double, _ at: CGRect?) -> Read {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        if woken.insert(pid).inserted, !bundle.hasPrefix("com.apple.") {
            // Chrome and Electron apps only describe themselves when asked.
            app.set("AXManualAccessibility", kCFBooleanTrue)
            if ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"].contains(bundle) { app.set("AXEnhancedUserInterface", kCFBooleanTrue) }
            usleep(700_000)
        }
        let start = Date()
        var r = Read(snap: Snapshot(app: name, bundle: bundle, window: "", elements: []), handles: [:], window: .zero, visited: 0, ms: 0, web: false)
        // A particular window can be asked for by its position.
        let asked = at.flatMap { want in (app.get(kAXWindowsAttribute) as? [AX])?.first { $0.frame.map { abs($0.minX - want.minX) + abs($0.minY - want.minY) + abs($0.width - want.width) < 8 } ?? false } }
        guard let win = asked ?? app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute) ?? (app.get(kAXWindowsAttribute) as? [AX])?.first else { return r }
        r.snap.window = win.string(kAXTitleAttribute) ?? ""
        r.window = win.frame ?? .zero
        var text = ""

        struct Node { var ax: AX; var clip: CGRect; var row: String?; var menu: Bool; var depth: Int }
        var stack = [Node(ax: win, clip: r.window, row: nil, menu: false, depth: 0)]
        // An open menu isn't inside the window.
        var menuOpen = false
        let bars = at != nil ? [] : [app.element(kAXMenuBarAttribute), app.element("AXExtrasMenuBar")].compactMap { $0 }
        if case let items = bars.flatMap({ $0.get(kAXChildrenAttribute) as? [AX] ?? [] }),
           let open = items.first(where: { $0.get(kAXSelectedAttribute) as? Bool == true }) {
            menuOpen = true
            stack += (open.get(kAXChildrenAttribute) as? [AX] ?? []).map { Node(ax: $0, clip: .infinite, row: nil, menu: true, depth: 1) }
        }
        while let n = stack.popLast(), r.visited < 4000, r.snap.elements.count < 400 {
            if Date().timeIntervalSince(start) > budget { break }
            r.visited += 1
            let v = n.ax.many(Self.names)
            guard let role = v[0] as? String else { continue }
            let sub = v[1] as? String ?? ""
            // Columns repeat what the rows already hold.
            if sub == "AXSecureTextField" || role == "AXColumn" { continue }
            let f = rect(v[5], v[6]) ?? .null
            let isRow = role == "AXRow" || sub == "AXOutlineRow" || sub == "AXTableRow"
            if !f.isNull, f.width > 0, f.height > 0, n.depth > 0, !f.intersects(n.clip) { continue }
            if role == "AXWebArea" { r.web = true }
            var kids = (v[12] as? [AX]) ?? (v[8] as? [AX]) ?? []
            if v[12] != nil, let all = v[8] as? [AX] { kids += all.filter { ($0.string(kAXRoleAttribute) ?? "") != "AXRow" } }
            let title = [v[2], v[3], v[10], v[9]].lazy.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
            let value = (v[4] as? String) ?? (v[4] as? NSNumber).map(\.stringValue)
            var row = n.row
            if isRow { row = Self.firstText(n.ax, 5); if row != nil { row = String(row!.prefix(80)) } }

            var kind: Role?
            switch role {
            case "AXButton": kind = .button
            case "AXMenuButton", "AXPopUpButton", "AXComboBox": kind = .popup
            case "AXLink": kind = .link
            case "AXTextField", "AXSearchField": kind = .field
            case "AXTextArea": kind = .area
            case "AXCheckBox", "AXSwitch", "AXRadioButton": kind = sub == "AXTabButton" ? .tab : .checkbox
            case "AXMenuItem": kind = .menuItem
            case "AXSlider": kind = .slider
            case "AXDisclosureTriangle": kind = .button
            case "AXStaticText": if let t = value ?? (title.isEmpty ? nil : title), text.count < 40_000 { text += t + "\n" }
            default: if isRow, row != nil { kind = .row }
            }
            let menu = n.menu || role == "AXMenu"
            // The red, yellow and green buttons have no title of their own.
            let light: WindowButton? = switch sub { case "AXCloseButton": .close; case "AXMinimizeButton": .minimise; case "AXZoomButton", "AXFullScreenButton": .full; default: nil }
            if let kind, (v[7] as? Bool) ?? true, !f.isNull, f.width >= 4, f.height >= 4 {
                var label = light?.rawValue ?? title
                if label.isEmpty, kind == .row { label = row ?? "" }
                if label.isEmpty, !kind.isText { label = Self.firstText(n.ax, 3) ?? "" }
                if label.isEmpty, kind.isText { label = n.ax.element(kAXTitleUIElementAttribute).flatMap { $0.string(kAXValueAttribute) ?? $0.string(kAXTitleAttribute) } ?? (kind == .area ? "Text" : "Field") }
                if kind == .area, let value, text.count < 40_000 { text += value + "\n" }
                let e = Element(id: nextID, role: kind, label: String(label.replacingOccurrences(of: "\n", with: " ").prefix(80)),
                                value: kind.isText || kind == .checkbox || kind == .slider || kind == .popup ? value.map { String($0.prefix(2000)) } : nil,
                                row: row, frame: f, inMenu: menu, focused: v[11] as? Bool ?? false)
                r.handles[nextID] = n.ax; nextID += 1
                r.snap.elements.append(e)
            }
            // Labels inside a plain button repeat its name.
            if kind == .button || kind == .menuItem && kids.isEmpty { continue }
            let clip = role == "AXScrollArea" && !f.isNull ? n.clip.intersection(f) : n.clip
            guard n.depth < 45 else { continue }
            // Sheets and menus go on top of the stack, so they're read first.
            let next = kids.map { Node(ax: $0, clip: menu ? .infinite : clip, row: row, menu: menu, depth: n.depth + 1) }
            stack += next.reversed()
        }
        // The names along the top of the screen: File, Edit and so on. The first is the Apple menu.
        if !menuOpen, at == nil, let bar = app.element(kAXMenuBarAttribute), let items = bar.get(kAXChildrenAttribute) as? [AX] {
            for i in items.dropFirst().prefix(12) {
                guard let t = i.string(kAXTitleAttribute), !t.isEmpty, let f = i.frame else { continue }
                r.handles[nextID] = i; r.snap.elements.append(Element(id: nextID, role: .tab, label: t + " menu", frame: f)); nextID += 1
            }
        }
        r.snap.text = text
        r.ms = Date().timeIntervalSince(start) * 1000
        return r
    }

    /// The small icons at the right of the menu bar, from every app that has one.
    func extras() async -> [(Element, AX)] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != getpid() && !Safety.offLimits($0.bundleIdentifier ?? "") }
            .map { ($0.processIdentifier, $0.localizedName ?? "", $0.bundleIdentifier ?? "") }
        return await withCheckedContinuation { c in queue.async {
            let start = Date(); var out: [(Element, AX)] = []
            for (pid, name, bundle) in apps where Date().timeIntervalSince(start) < 0.5 {
                let a = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(a, 0.05)
                for i in a.element("AXExtrasMenuBar")?.get(kAXChildrenAttribute) as? [AX] ?? [] {
                    guard let f = i.frame, f.width > 2 else { continue }
                    let own = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].lazy.compactMap { i.string($0) }.first { !$0.isEmpty }
                    var e = Element(id: self.nextID, role: .button, label: own ?? name, frame: f); self.nextID += 1
                    e.place = own == nil || own == name ? "the menu bar" : "the menu bar, \(name)"; e.bundle = bundle; out.append((e, i))
                }
            }
            c.resume(returning: out)
        } }
    }

    private static func firstText(_ e: AX, _ depth: Int) -> String? {
        for k in (e.get(kAXChildrenAttribute) as? [AX] ?? []).prefix(8) {
            let v = k.many([kAXRoleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute])
            let role = v[0] as? String
            if role == "AXStaticText" || role == "AXTextField" || role == "AXCell" {
                if let t = [v[1], v[2], v[3]].compactMap({ $0 as? String }).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { return t }
            }
            if depth > 1, role != "AXButton", let t = firstText(k, depth - 1) { return t }
        }
        return nil
    }
}
