import AppKit
import Carbon.HIToolbox
import HaskapCore

/// The real Mac, as the agent sees and touches it.
@MainActor final class Mac: World {
    static let mark: Int64 = 0x4A5CAB
    let reader = WindowReader(), sight: Sight
    var target: NSRunningApplication
    private var last: WindowReader.Read?
    private var handles: [Int: AX] = [:]
    /// Set by the app: when the person last touched the mouse.
    var lastTouch: () -> Date = { .distantPast }
    var tapped: () -> Void = {}
    var aimed: (CGPoint, String) -> Void = { _, _ in }
    private let source: CGEventSource? = { let s = CGEventSource(stateID: .privateState); s?.userData = Mac.mark; return s }()

    init(target: NSRunningApplication, brain: Brain) { self.target = target; sight = Sight(brain) }

    func look() async throws -> Snapshot {
        try Task.checkCancellation()
        if target.isTerminated { throw Stopped("\(target.localizedName ?? "The app") closed.") }
        let r = await reader.read(target)
        last = r
        if handles.count > 1600 { handles = [:] }
        handles.merge(r.handles) { $1 }
        return r.snap
    }
    func around() async throws -> [Element] {
        var out: [Element] = []
        struct Win { let pid: pid_t, frame: CGRect }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w -> Win? in
            guard w[kCGWindowLayer as String] as? Int == 0, w[kCGWindowAlpha as String] as? Double ?? 1 > 0.05, let p = w[kCGWindowOwnerPID as String] as? pid_t, p != getpid(),
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b), f.width > 80, f.height > 60 else { return nil }
            return Win(pid: p, frame: f)
        }
        // The list runs front to back, so anything under an earlier window is hidden.
        var ahead: [CGRect] = [], read = 0
        for w in list {
            defer { ahead.append(w.frame) }
            let front = w.pid == target.processIdentifier && last.map { abs($0.window.minX - w.frame.minX) + abs($0.window.minY - w.frame.minY) + abs($0.window.width - w.frame.width) < 8 } ?? false
            let spots = [0.1, 0.5, 0.9].flatMap { x in [0.1, 0.5, 0.9].map { CGPoint(x: w.frame.minX + x * w.frame.width, y: w.frame.minY + $0 * w.frame.height) } }
            guard !front, read < 4, spots.contains(where: { p in !ahead.contains { $0.contains(p) } }),
                  let app = NSRunningApplication(processIdentifier: w.pid), !Safety.offLimits(app.bundleIdentifier ?? "") else { continue }
            read += 1
            let r = await reader.read(app, budget: 0.2, at: w.frame)
            handles.merge(r.handles) { $1 }
            for var e in r.snap.elements where !ahead.contains(where: { $0.contains(CGPoint(x: e.frame.midX, y: e.frame.midY)) }) {
                e.place = r.snap.app; e.bundle = r.snap.bundle; e.focused = false; out.append(e)
            }
        }
        for (e, h) in await reader.extras() { handles[e.id] = h; out.append(e) }
        for (i, d) in Dock.icons(apps: false).enumerated() where !d.name.isEmpty {
            guard let f = d.ax.frame else { continue }
            var e = Element(id: 1_000_000_000 + i, role: .button, label: d.name, frame: f); e.place = "the Dock"; e.bundle = "com.apple.dock"
            handles[e.id] = d.ax; out.append(e)
        }
        return out
    }
    func focus(on e: Element) async throws {
        guard let h = handles[e.id], let a = NSRunningApplication(processIdentifier: h.pid) else { throw Stopped("That's no longer on screen.") }
        target = a
        if let w = h.element(kAXWindowAttribute) { w.set(kAXMainAttribute, kCFBooleanTrue) }
    }
    func nameIcons(_ s: Snapshot, goal: String) async throws -> Snapshot {
        try await sight.nameIcons(s, pid: target.processIdentifier, window: last?.window ?? .zero)
    }
    func see(_ goal: String) async throws -> [Element] {
        guard Sight.allowed else { throw Stopped("I couldn't find that in \(target.localizedName ?? "this app") from its text. Allow Screen Recording in Setup so I can look.") }
        return try await sight.see(goal, app: target.localizedName ?? "", pid: target.processIdentifier, window: last?.window ?? .zero)
    }

    func still(_ e: Element) async -> Bool {
        guard let h = handles[e.id] else { return await sight.unchanged(e, pid: target.processIdentifier, window: last?.window ?? .zero) }
        guard let f = h.frame else { return false }
        return abs(f.midX - e.frame.midX) < 6 && abs(f.midY - e.frame.midY) < 6 && (h.get(kAXEnabledAttribute) as? Bool ?? true)
    }

    // MARK: Apps

    private static let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
    private lazy var apps: [String: URL] = {
        var m: [String: URL] = ["finder": URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), "safari": URL(fileURLWithPath: "/Applications/Safari.app")]
        for d in Self.folders { for f in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".app") { m[String(f.dropLast(4)).lowercased()] = URL(fileURLWithPath: d + "/" + f) } }
        return m
    }()
    private lazy var dock = Dock.icons()
    static let nicknames = ["chrome": "google chrome", "settings": "system settings", "system preferences": "system settings", "code": "visual studio code", "word": "microsoft word", "excel": "microsoft excel"]
    func installed(_ n: String) -> String? {
        let k = n.lowercased().trimmingCharacters(in: .whitespaces)
        if let u = apps[k] ?? Self.nicknames[k].flatMap({ apps[$0] }) { return u.deletingPathExtension().lastPathComponent }
        // Some apps, like games started by a launcher, only exist in the Dock or as a running program.
        // Their names often carry a version, so "minecraft" also matches "Minecraft 1.21".
        let names = dock.map(\.name) + NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        if let same = names.first(where: { $0.lowercased() == k }) { return same }
        let near = Set(names.filter { k.count > 3 && Shortlist.words($0).starts(with: Shortlist.words(k)) })
        return near.count == 1 ? near.first : nil
    }
    func open(_ name: String) async throws {
        guard let u = apps[name.lowercased()] else {
            if let icon = Dock.icons().first(where: { $0.name == name }) {
                if let f = icon.ax.frame { aimed(CGPoint(x: f.midX, y: f.midY), name); try await Task.sleep(for: .milliseconds(180)); tapped() }
                AXUIElementPerformAction(icon.ax, kAXPressAction as CFString)
            } else if let r = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) { r.activate() }
            else { throw Stopped("I couldn't find an app called \(name).") }
            let old = target.processIdentifier
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(150))
                if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != old, f.processIdentifier != getpid() { target = f; return }
            }
            if target.localizedName == name { return }
            throw Stopped("I clicked \(name), but it didn't come to the front.")
        }
        let c = NSWorkspace.OpenConfiguration(); c.activates = true
        do { target = try await NSWorkspace.shared.openApplication(at: u, configuration: c) } catch { throw Stopped("\(name) wouldn't open.") }
        // Wait for its first window.
        for _ in 0..<30 { try await Task.sleep(for: .milliseconds(150)); if try await !look().window.isEmpty || !(last?.snap.elements.isEmpty ?? true) { return } }
    }

    // MARK: Hands

    func click(_ e: Element, borrow: Bool) async throws -> Click {
        // Let the agent's pointer arrive first, so the person sees what's about to be clicked.
        try await Task.sleep(for: .milliseconds(borrow ? 0 : 180)); tapped()
        if !borrow, let h = handles[e.id] {
            let a = h.actions
            if let act = [kAXPressAction, kAXPickAction, kAXConfirmAction, "AXOpen"].first(where: a.contains) {
                // Some apps answer "can't complete" after opening a dialog, so this still counts as pressed.
                let r = AXUIElementPerformAction(h, act as CFString)
                if r == .success || r == .cannotComplete { return .pressed }
            }
            if e.role == .row, h.canSet(kAXSelectedAttribute), h.set(kAXSelectedAttribute, kCFBooleanTrue) { return .pressed }
            if e.role.isText, h.set(kAXFocusedAttribute, kCFBooleanTrue) { return .pressed }
        }
        let p = CGPoint(x: e.frame.midX, y: e.frame.midY)
        if !borrow { return tap(p, pid: target.processIdentifier) ? .sent : .failed }

        guard Date().timeIntervalSince(lastTouch()) > 0.5 else { return .failed }
        target.activate(); try await Task.sleep(for: .milliseconds(180))
        // Never click through onto another app's window.
        var hit: AX?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit)
        if let hit, hit.pid != target.processIdentifier, hit.pid != getpid() { return .failed }
        let home = CGEvent(source: nil)?.location ?? p
        let ok = tap(p, pid: nil)
        try await Task.sleep(for: .milliseconds(60))
        CGWarpMouseCursorPosition(home); CGAssociateMouseAndMouseCursorPosition(1)
        return ok ? .borrowed : .failed
    }

    private func tap(_ p: CGPoint, pid: pid_t?) -> Bool {
        var num: Int64 = 0
        if let pid, let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            num = list.first { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }?.contains(p) == true }?[kCGWindowNumber as String] as? Int64 ?? 0
        }
        for t in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let ev = CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left) else { return false }
            ev.setIntegerValueField(.mouseEventClickState, value: 1)
            ev.setIntegerValueField(.eventSourceUserData, value: Self.mark)
            if let pid {
                ev.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: num)
                ev.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: num)
                ev.postToPid(pid)
            } else { ev.post(tap: .cghidEventTap) }
            usleep(25_000)
        }
        return true
    }

    func type(_ text: String, into e: Element?) async throws -> Bool? {
        let app = AXUIElementCreateApplication(target.processIdentifier)
        var h = e.flatMap { handles[$0.id] }
        if let h { h.set(kAXFocusedAttribute, kCFBooleanTrue) } else if let e { _ = try await click(e, borrow: true); try await Task.sleep(for: .milliseconds(150)) }
        if h == nil { h = app.element(kAXFocusedUIElementAttribute) }
        if h?.string(kAXSubroleAttribute) == "AXSecureTextField" { throw Stopped("I don't fill in passwords.") }
        func arrived() -> Bool? { h?.string(kAXValueAttribute).map { $0.contains(text) } }

        let single = e?.role == .field, length = (h?.string(kAXValueAttribute) as NSString?)?.length ?? 0
        if let h, h.canSet(kAXSelectedTextRangeAttribute) {
            var r = single ? CFRange(location: 0, length: length) : CFRange(location: length, length: 0)
            if let v = AXValueCreate(.cfRange, &r), e != nil { h.set(kAXSelectedTextRangeAttribute, v) }
        }
        // Web pages ignore text set directly, so they get key presses.
        if last?.web != true, let h, h.canSet(kAXSelectedTextAttribute), h.set(kAXSelectedTextAttribute, text as CFString) {
            try await Task.sleep(for: .milliseconds(60))
            if arrived() == true { return true }
            if (h.string(kAXValueAttribute) as NSString?)?.length ?? 0 != length { return false }
        }
        if let h, h.get(kAXFocusedAttribute) as? Bool != true { target.activate(); try await Task.sleep(for: .milliseconds(150)); h.set(kAXFocusedAttribute, kCFBooleanTrue) }
        let u = Array(text.utf16)
        for i in stride(from: 0, to: u.count, by: 12) {
            try Task.checkCancellation()
            let part = Array(u[i..<min(i + 12, u.count)])
            for down in [true, false] {
                guard let ev = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return false }
                ev.flags = []; ev.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part)
                ev.setIntegerValueField(.eventSourceUserData, value: Self.mark); ev.postToPid(target.processIdentifier)
            }
            try await Task.sleep(for: .milliseconds(12))
        }
        try await Task.sleep(for: .milliseconds(120))
        return arrived()
    }

    static let codes: [String: Int] = ["a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I,
        "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, "return": kVK_Return, "enter": kVK_Return,
        "tab": kVK_Tab, "space": kVK_Space, "escape": kVK_Escape, "esc": kVK_Escape, "delete": kVK_Delete, "backspace": kVK_Delete, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow]
    func key(_ combo: String) async throws {
        var flags: CGEventFlags = [], code: Int?
        for p in combo.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "+").map(String.init) {
            switch p {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: code = Self.codes[p]
            }
        }
        guard let code else { throw Stopped("I don't know the key “\(combo)”.") }
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { continue }
            ev.flags = flags; ev.setIntegerValueField(.eventSourceUserData, value: Self.mark); ev.postToPid(target.processIdentifier)
        }
    }

    func scroll(_ pages: Int) async throws {
        if last == nil { _ = try await look() }
        let w = last?.window ?? .zero
        for _ in 0..<6 {
            guard let ev = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: Int32(CGFloat(pages) * max(w.height, 300) / 9), wheel2: 0, wheel3: 0) else { return }
            ev.location = CGPoint(x: w.midX, y: w.midY); ev.setIntegerValueField(.eventSourceUserData, value: Self.mark)
            ev.postToPid(target.processIdentifier); try await Task.sleep(for: .milliseconds(16))
        }
    }

    func window(_ b: WindowButton) async throws {
        let app = AXUIElementCreateApplication(target.processIdentifier), name = target.localizedName ?? "This app"
        guard let w = app.element(kAXFocusedWindowAttribute) ?? app.element(kAXMainWindowAttribute) ?? (app.get(kAXWindowsAttribute) as? [AX])?.first else { throw Stopped("\(name) has no window open.") }
        if b == .full, let on = w.get("AXFullScreen") as? Bool {
            guard w.set("AXFullScreen", (on ? kCFBooleanFalse : kCFBooleanTrue)!) else { throw Stopped("\(name) doesn't allow full screen here.") }
            return
        }
        let key = b == .close ? kAXCloseButtonAttribute : b == .minimise ? kAXMinimizeButtonAttribute : kAXZoomButtonAttribute
        guard let button = w.element(key), button.get(kAXEnabledAttribute) as? Bool ?? true else { throw Stopped("\(name) doesn't offer that button on this window.") }
        if let f = button.frame { aimed(CGPoint(x: f.midX, y: f.midY), b.rawValue); try await Task.sleep(for: .milliseconds(180)); tapped() }
        let r = AXUIElementPerformAction(button, kAXPressAction as CFString)
        guard r == .success || r == .cannotComplete else { throw Stopped("\(name) ignored the button.") }
        guard b == .close else { return }
        // A window that stays open is usually asking about unsaved changes. That's the person's call.
        for _ in 0..<12 { try await Task.sleep(for: .milliseconds(100)); if w.string(kAXRoleAttribute) == nil { return } }
        if (app.get(kAXWindowsAttribute) as? [AX])?.contains(where: { CFEqual($0, w) }) == true { throw Stopped("\(name) didn't close the window. It may be asking about unsaved changes.") }
    }
    func quit(_ name: String?) async throws {
        let a = name == nil ? target : NSWorkspace.shared.runningApplications.first { $0.localizedName == name || ($0.bundleURL?.deletingPathExtension().lastPathComponent == name && $0.activationPolicy == .regular) }
        guard let a else { throw Stopped("\(name ?? "That app") isn't open.") }
        // A normal quit, so the app can still ask about unsaved work.
        guard a.terminate() else { throw Stopped("\(a.localizedName ?? "The app") wouldn't quit.") }
        for _ in 0..<30 { if a.isTerminated { return }; try await Task.sleep(for: .milliseconds(100)) }
        throw Stopped("\(a.localizedName ?? "The app") is still open. It may be asking about unsaved work.")
    }

    func volume(_ change: Int?) async throws {
        let s = change.map { "set volume output volume ((output volume of (get volume settings)) + (\($0)))" } ?? "set volume with output muted"
        var err: NSDictionary?
        NSAppleScript(source: s)?.executeAndReturnError(&err)
        if err != nil { throw Stopped("I couldn't change the volume.") }
    }
}
