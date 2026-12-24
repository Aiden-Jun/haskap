import Foundation

public enum Click: Sendable { case pressed, sent, borrowed, failed }

@MainActor public protocol World: AnyObject {
    func look() async throws -> Snapshot
    /// Everything else visible on the monitor: other windows, menu bar icons and the Dock.
    func around() async throws -> [Element]
    /// Makes the app that owns this control the one being worked on.
    func focus(on e: Element) async throws
    /// Names unlabelled icons from their pictures. Returns the snapshot with any new names.
    func nameIcons(_ s: Snapshot, goal: String) async throws -> Snapshot
    /// Looks at a picture of the window when its text isn't enough.
    func see(_ goal: String) async throws -> [Element]
    /// Whether the control is still where it was, with nothing in the way.
    func still(_ e: Element) async -> Bool
    func installed(_ name: String) -> String?
    func open(_ app: String) async throws
    func click(_ e: Element, borrow: Bool) async throws -> Click
    /// True when the text was read back, false when it clearly didn't arrive, nil when it can't be read.
    func type(_ text: String, into e: Element?) async throws -> Bool?
    func key(_ combo: String) async throws
    func scroll(_ pages: Int) async throws
    func volume(_ change: Int?) async throws
    func window(_ b: WindowButton) async throws
    func quit(_ app: String?) async throws
}

@MainActor public protocol Face: AnyObject {
    func status(_ s: String)
    func aim(_ e: Element?, _ label: String)
    func confirm(_ question: String) async throws -> Bool
    func ask(_ question: String) async throws -> String?
    /// Waits while paused and throws when stopped.
    func checkpoint() async throws
}

@MainActor public final class Agent {
    let brain: Thinking, world: World, face: Face
    public private(set) var log: [String] = []
    static let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser"]
    var hasWords = false
    var known = "", typed: String?, actions = 0, silent = 0
    var began = Date()
    public var settle = (react: 1.5, calm: 3.0, tick: 0.15)

    public init(brain: Thinking, world: World, face: Face) { self.brain = brain; self.world = world; self.face = face }

    /// Runs a request to the end. Throws `Stopped` with a reason when it can't finish.
    public func run(_ request: String) async throws -> String {
        brain.begin()
        known = request; hasWords = Rules.needsWriting(request); typed = nil; actions = 0; silent = 0; log = []; began = Date()
        let goals = Rules.split(request)
        var done: [String] = []
        for g in goals {
            let before = log.count
            try await pursue(g)
            done.append(log[before...].last ?? g)
        }
        return log.isEmpty ? "Done" : log.last!
    }

    func budget() throws {
        if actions >= Limits.actions { throw Stopped("I stopped after \(Limits.actions) actions without finishing.") }
        if Date().timeIntervalSince(began) > Limits.seconds { throw Stopped("I stopped because this was taking over 3 minutes.") }
    }

    func pursue(_ goal: String) async throws {
        if let i = Rules.instant(goal, app: world.installed) { return try await instant(i) }
        var done: [String] = [], tried: [String: Int] = [:], doubted = false, looked = false, seen: [Element] = []

        for round in 0... {
            try await face.checkpoint(); try budget()
            face.status(round == 0 ? "Looking" : "Checking the screen")
            var snap = try await world.look()
            if !seen.isEmpty { snap.elements += seen; seen = [] }
            var row = try await chooseRow(goal, snap)
            var options = prepare(goal, snap, row, tried)
            // Only the first look can end in one click, so later rounds go straight to the thinker.
            var first = FirstLook(simple: false, routeConfidence: 0, pick: nil, pickConfidence: 0, hard: 0)
            if round == 0 { first = try await brain.first(goal: goal, done: done, snap: snap, options: options.prefix(Limits.shortlist).map(\.name)) }

            let quick = round == 0 && !Rules.needsWriting(goal)
            func sure() -> Bool {
                guard quick, let p = first.pick, options.indices.contains(p) else { return false }
                if first.pickConfidence >= Limits.confident, Shortlist.names(goal, options[p].element),
                   options.filter({ Shortlist.names(goal, $0.element) }).count == 1 { return true }
                return first.pickConfidence >= (options[p].element.place == nil ? Limits.oneClick : Limits.oneClickElsewhere) && (first.simple || first.routeConfidence < Limits.hard)
            }
            if !sure(), !brain.crowded, snap.elements.contains(where: { !$0.isNamed }) {
                snap = try await world.nameIcons(snap, goal: goal)
                row = try await chooseRow(goal, snap)
                let again = prepare(goal, snap, row, tried)
                if again.map(\.name) != options.map(\.name) {
                    options = again
                    if round == 0 { first = try await brain.first(goal: goal, done: done, snap: snap, options: options.prefix(Limits.shortlist).map(\.name)) }
                }
            }

            // Nothing in front fits, or the request names another app, so look at the whole monitor.
            if round == 0, !sure() || options.contains(where: { $0.element.id == -1 }) {
                let more = try await world.around()
                if !more.isEmpty {
                    snap.elements += more; row = try await chooseRow(goal, snap); options = prepare(goal, snap, row, tried)
                    first = try await brain.first(goal: goal, done: done, snap: snap, options: options.prefix(Limits.shortlist).map(\.name))
                }
            }

            var step: Step, single = false
            if sure(), let p = first.pick, options.indices.contains(p) {
                step = Step(.click, options[p].name); single = true
            } else if round == 0, first.pick == nil, !Self.browsers.contains(snap.bundle),
                      (first.simple && first.routeConfidence >= Limits.confident && first.pickConfidence >= Limits.absent) || first.here < Limits.elsewhere {
                // Nothing on screen fits. The picture may still show it, but don't let the thinker wander.
                // The request may name another app, which the thinker can open.
                if options.contains(where: { $0.element.id == -1 }) {
                    face.status("Thinking")
                    step = try await decide(goal, done, snap, options, hard: first.hard)
                } else if first.here < Limits.elsewhere {
                    throw Stopped("I can't see a way to do that on screen. Open the right app first.")
                } else { step = Step(.click, "none") }
            } else {
                face.status("Thinking")
                step = try await decide(goal, done, snap, options, hard: first.hard)
            }
            // A target that matches nothing means the text wasn't enough, so look at the picture once.
            if step.target == "none", step.verb == .click || step.verb == .type {
                guard !looked else { throw Stopped("I couldn't find a way to do that in \(snap.app).") }
                looked = true; face.status("Looking at the picture")
                seen = try await world.see(goal)
                if seen.isEmpty { throw Stopped("I couldn't find that in \(snap.app).") }
                continue
            }

            switch step.verb {
            case .finish:
                let sure = try await brain.met(goal: goal, done: done, snap: snap)
                if sure >= 0.5 { return }
                if doubted {
                    if done.isEmpty { throw Stopped("I couldn't tell how to do that.") }
                    log.append("I think that's done, but please check."); return
                }
                doubted = true; done.append("checked, but the goal doesn't look finished yet"); continue
            case .ask:
                guard let a = try await face.ask(step.text.isEmpty ? "I need more detail to continue." : step.text), !a.isEmpty
                else { throw Stopped("Stopped, because I needed that detail.") }
                known += "\n" + a; hasWords = true; done.append("asked '\(step.text)', the user answered '\(a)'"); actions += 1; continue
            case .read:
                face.status("Reading")
                let page = snap.text.isEmpty ? snap.elements.map(\.described).joined(separator: "\n") : snap.text
                let n = try await brain.note(goal: goal, text: page)
                known += "\n" + page + "\n" + n; hasWords = true; done.append("read the screen and noted: \(n)"); actions += 1; continue
            case .wait:
                try await pause(1); done.append("waited"); actions += 1; continue
            default: break
            }

            let id = "\(step.verb.rawValue)|\(step.target)|\(step.text)"
            tried[id, default: 0] += 1
            if tried[id]! > 2 { throw Stopped("I kept coming back to “\(step.target)”, so I stopped.") }
            let what = try await act(step, options, snap)
            done.append(what.said); if what.worked { log.append(what.said); silent = 0 } else { silent += 1 }
            if silent >= 2 { throw Stopped("The last two actions had no visible effect, so I stopped. Last tried: \(step.target)") }
            if single, what.worked { return }
        }
    }

    func chooseRow(_ goal: String, _ snap: Snapshot) async throws -> String? {
        // One entry per real row, so two rows with the same name stay ambiguous.
        let rows = snap.elements.filter { $0.role == .row }.map(\.label)
        let names = rows.isEmpty ? Array(Set(snap.elements.compactMap(\.row))) : rows
        switch Shortlist.row(goal, names) {
        case .none: return nil
        case .one(let r): return r
        case .several(let r):
            if Set(r).count == 1 { throw Stopped("There are \(r.count) items called “\(r[0])”. Select the one you mean, then ask again.") }
            guard let a = try await face.ask("Which one: \(r.prefix(4).joined(separator: ", "))?") else { throw Stopped("Stopped.") }
            known += "\n" + a
            if case .one(let one) = Shortlist.row(a, r) { return one }
            throw Stopped("I couldn't tell which one you meant.")
        }
    }

    func prepare(_ goal: String, _ snap: Snapshot, _ row: String?, _ tried: [String: Int]) -> [(name: String, element: Element)] {
        let e = row.map { Shortlist.keep(row: $0, snap.elements) } ?? snap.elements
        var m = Shortlist.menu(Array(Shortlist.rank(goal, e).prefix(Limits.options)))
        // Apps named in the goal can be opened even though they aren't on screen.
        for w in Shortlist.words(goal) where w.count > 2 {
            if let app = world.installed(w), app != snap.app, !m.contains(where: { $0.name == app }) {
                m.append((app, Element(id: -1, role: .other, label: app)))
            }
        }
        return m.filter { tried["click|\($0.name)|", default: 0] < 2 }
    }

    func decide(_ goal: String, _ done: [String], _ snap: Snapshot, _ options: [(name: String, element: Element)], hard: Double) async throws -> Step {
        let names = options.map(\.name)
        // When both models don't fit in memory, thinking once is quicker than swapping to double-check.
        if hard < Limits.hard, !brain.crowded, let s = try await brain.next(goal: goal, done: done, snap: snap, options: names, think: false),
           try await brain.approves(s, goal: goal, done: done, snap: snap, options: names) >= Limits.confident { return s }
        try await face.checkpoint()
        face.status("Thinking harder")
        guard let s = try await brain.next(goal: goal, done: done, snap: snap, options: names, think: true) else { throw Stopped("I couldn't work out the next step.") }
        return s
    }

    func act(_ step: Step, _ options: [(name: String, element: Element)], _ snap: Snapshot) async throws -> (said: String, worked: Bool) {
        var step = step
        let e = options.first { $0.name == step.target }?.element
        actions += 1
        // Never write a message the person didn't describe.
        if step.verb == .type, e?.role == .area, !hasWords {
            guard let a = try await face.ask("What should I write?"), !a.isEmpty else { throw Stopped("It's ready for you to write.") }
            known += "\n" + a; hasWords = true; step.text = a
        }
        if step.verb == .type, let bad = Safety.invented(step.text, known: known + "\n" + snap.text + "\n" + options.map(\.name).joined(separator: "\n")) {
            guard let a = try await face.ask("What should I use instead of “\(bad)”?"), !a.isEmpty else { throw Stopped("Stopped, because I didn't have that detail.") }
            known += "\n" + a; step.text = step.text.replacingOccurrences(of: bad, with: a)
        }
        let show = e.map { $0.isNamed ? $0.label : "this" } ?? step.target
        if step.verb == .click || step.verb == .type { face.aim(e, step.verb == .type ? "Typing" : show) }

        var asked = false
        switch Safety.check(step, on: e, in: snap, typed: typed) {
        case .allow: break
        case .refuse(let why): throw Stopped(why)
        case .confirm(let q):
            guard try await face.confirm(q) else { throw Stopped("Okay, I left “\(show)” alone.") }
            asked = true
        }
        try await face.checkpoint()
        if let e, e.place != nil { try await world.focus(on: e) }
        if let e, e.id >= 0, step.verb == .click || step.verb == .type, await !world.still(e) {
            return ("the screen moved before '\(show)' could be used", false)
        }

        let before = try await world.look().signature
        switch step.verb {
        case .open:
            face.status("Opening \(step.target)")
            guard let app = world.installed(step.target) else { return ("couldn't find an app called \(step.target)", false) }
            try await world.open(app)
            _ = try await settled(from: before)
            return ("opened \(app)", true)
        case .click where e?.id == -1:
            // Clicking an app's name means switching to it.
            try await world.open(step.target); _ = try await settled(from: before)
            return ("opened \(step.target)", true)
        case .click:
            guard let e else { return ("couldn't find '\(step.target)'", false) }
            face.status("Clicking \(show)")
            let how = try await world.click(e, borrow: false)
            if try await settled(from: before) { return ("clicked \(show)", true) }
            // Only a click the app ignored is safe to try again, and never one that needed a yes.
            if how == .sent || how == .failed, !asked {
                try await face.checkpoint()
                if try await world.click(e, borrow: true) == .borrowed, try await settled(from: before) { return ("clicked \(show)", true) }
            }
            if e.role.isText { return ("clicked \(show)", true) }
            return ("clicked \(show), but nothing visibly changed", false)
        case .type:
            face.status("Typing")
            let ok = try await world.type(step.text, into: e)
            typed = step.text
            let moved = try await settled(from: before)
            if ok ?? moved { return ("typed '\(step.text.prefix(80))' in \(e?.label ?? "the current field")", true) }
            return ("tried to type in \(show), but the text didn't arrive", false)
        case .key:
            face.status("Pressing \(step.text)")
            try await world.key(step.text)
            return try await settled(from: before) ? ("pressed \(step.text)", true) : ("pressed \(step.text), but nothing visibly changed", false)
        case .scroll:
            face.status("Scrolling")
            try await world.scroll(step.text.lowercased().contains("up") ? 1 : -1)
            return try await settled(from: before) ? ("scrolled", true) : ("scrolled, but nothing moved", false)
        default: return ("", true)
        }
    }

    /// Waits for the screen to react, then for it to stay still. False if it never reacted.
    func settled(from before: Int) async throws -> Bool {
        var last = before
        let t = Date()
        while Date().timeIntervalSince(t) < settle.react {
            try await pause(settle.tick); last = try await world.look().signature
            if last != before { break }
        }
        guard last != before else { return false }
        let c = Date()
        while Date().timeIntervalSince(c) < settle.calm {
            try await pause(settle.tick)
            let now = try await world.look().signature
            if now == last { return true }
            last = now
        }
        return true
    }

    func pause(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }

    func instant(_ i: Instant) async throws {
        try await face.checkpoint(); actions += 1
        switch i {
        case .open(let a): face.status("Opening \(a)"); try await world.open(a); log.append("Opened \(a)")
        case .volume(let v): try await world.volume(v); log.append(v > 0 ? "Turned it up" : "Turned it down")
        case .window(let b):
            face.status(b.rawValue); try await world.window(b); log.append(b == .close ? "Closed the window" : b == .minimise ? "Minimised the window" : "Switched full screen")
        case .quit(let a):
            let name: String
            if let a { name = a } else { name = try await world.look().app }
            guard try await face.confirm("Quit \(name)?") else { throw Stopped("Okay, I left \(name) open.") }
            try await face.checkpoint(); try await world.quit(a); log.append("Quit \(name)")
        case .mute: try await world.volume(nil); log.append("Muted")
        case .scroll(let p): try await world.scroll(p); log.append("Scrolled")
        case .key(let k):
            let s = try await world.look()
            try await gate(Step(.key, "", k), nil, s); try await world.key(k); log.append("Pressed \(k)")
        case .type(let t):
            let s = try await world.look(), f = s.elements.first { $0.focused && $0.role.isText }
            try await gate(Step(.type, "", t), f, s)
            if try await world.type(t, into: f) == false { throw Stopped("The text didn't arrive. Click where it should go, then try again.") }
            typed = t; log.append("Typed it")
        }
    }

    func gate(_ s: Step, _ e: Element?, _ snap: Snapshot) async throws {
        switch Safety.check(s, on: e, in: snap, typed: typed) {
        case .allow: return
        case .refuse(let w): throw Stopped(w)
        case .confirm(let q): if try await !face.confirm(q) { throw Stopped("Okay, I left it alone.") }
        }
    }
}
