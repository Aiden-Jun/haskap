import AppKit
import Carbon.HIToolbox
import HaskapCore
import SwiftUI

@MainActor final class Haskap: NSObject, NSApplicationDelegate, Face {
    let ollama = Ollama(), bar = Bar(), mouse = AgentMouse(), voice = Voice()
    lazy var setup = SetupModel(ollama)
    private var item: NSStatusItem!, setupWindow: NSWindow?, hotkey: EventHotKeyRef?
    private var job: Task<Void, Never>?, mac: Mac?, target: NSRunningApplication?
    private var yes: CheckedContinuation<Bool, Error>?, reply: CheckedContinuation<String?, Error>?
    private var paused = false, lastTouch = Date.distantPast, lastEscape = Date.distantPast, held: Task<Void, Never>?, pressure: DispatchSourceMemoryPressure?
    var m: BarModel { bar.model }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let r = ImageRenderer(content: Berry().fill(.black).frame(width: 15, height: 15)); r.scale = 2
        item.button?.image = r.nsImage; item.button?.image?.isTemplate = true; item.button?.setAccessibilityLabel("Haskap")
        let menu = NSMenu()
        for (t, s) in [("Ask Haskap", #selector(ask as () -> Void)), ("Setup", #selector(openSetup))] { menu.addItem(withTitle: t, action: s, keyEquivalent: "").target = self }
        menu.addItem(.separator()); menu.addItem(withTitle: "Quit Haskap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.menu = menu

        m.submit = { [weak self] in self?.begin($0) }; m.stop = { [weak self] in self?.halt() }; m.resume = { [weak self] in self?.setPaused(false) }
        m.answer = { [weak self] a in self?.yes?.resume(returning: a); self?.yes = nil }
        m.reply = { [weak self] a in self?.reply?.resume(returning: a); self?.reply = nil }
        listen(); watch()
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        p.setEventHandler { [weak self] in Task { @MainActor in if let self, self.job == nil { await self.ollama.unloadThinker() } } }
        p.resume(); pressure = p
        // The first text recognition is slow, so do it before it's needed.
        if Sight.allowed, let i = r.cgImage { Task { _ = await Sight.lines(i) } }
        Task { await setup.refresh(); if setup.ready { m.request = "Haskap is ready"; m.status = "Press ⌥Space and tell me what to do. You'll find me in the menu bar."; m.phase = .done; bar.show(key: false); bar.close(after: 5) } else { openSetup() } }
    }

    // MARK: Hotkey and stopping

    private func listen() {
        var kinds = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)), EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, e, me in
            let down = GetEventKind(e) == UInt32(kEventHotKeyPressed), app = Unmanaged<Haskap>.fromOpaque(me!).takeUnretainedValue()
            MainActor.assumeIsolated { down ? app.pressed() : app.released() }
            return noErr
        }, 2, &kinds, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: 0x48534B50, id: 1), GetApplicationEventTarget(), 0, &hotkey)
    }
    private func pressed() {
        guard job == nil else { bar.show(key: false); return }
        if bar.visible, m.phase == .idle { bar.close(); return }
        ask()
        held = Task {
            try? await Task.sleep(for: .milliseconds(350)); guard !Task.isCancelled else { return }
            guard Voice.allowed else { openSetup(); return }
            do { try voice.start { [weak self] in self?.m.text = $0 }; m.phase = .listening } catch { finish(.failed, (error as? Stopped)?.why ?? "The microphone couldn't start.") }
        }
    }
    private func released() {
        held?.cancel(); held = nil
        guard voice.on else { return }
        Task { let t = await voice.finish(); t.isEmpty ? { m.phase = .idle; bar.show(key: true) }() : begin(t) }
    }
    private func watch() {
        let types: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged]
        NSEvent.addGlobalMonitorForEvents(matching: types) { [weak self] e in MainActor.assumeIsolated { self?.saw(e) } }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard Int(e.keyCode) == kVK_Escape else { return e }
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.job == nil { self.voice.stop(); self.bar.close(); self.m.phase = .idle } else { self.escape() }
            }
            return nil
        }
    }
    private func saw(_ e: NSEvent) {
        if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == Mac.mark { return }
        if e.type != .keyDown { lastTouch = Date() }
        guard job != nil, e.type != .mouseMoved else { return }
        if e.type == .keyDown, Int(e.keyCode) == kVK_Escape { escape(); return }
        guard yes == nil, reply == nil, let pid = mac?.target.processIdentifier else { return }
        let mine: Bool
        if e.type == .keyDown { mine = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid } else {
            var hit: AX?; let p = AgentMouse.flip(NSEvent.mouseLocation)
            AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit); mine = hit?.pid == pid
        }
        if mine { setPaused(true) }
    }
    private func escape() { if Date().timeIntervalSince(lastEscape) < 0.8 { halt() }; lastEscape = Date() }
    private func setPaused(_ p: Bool) {
        guard paused != p, job != nil else { return }
        paused = p; m.phase = p ? .paused : .working; if p { m.status = "Paused while you use \(mac?.target.localizedName ?? "the app")" }
    }
    func halt() {
        job?.cancel()
        yes?.resume(throwing: CancellationError()); yes = nil; reply?.resume(throwing: CancellationError()); reply = nil
    }

    // MARK: Running

    @objc func ask() {
        let f = NSWorkspace.shared.frontmostApplication
        if let f, f.processIdentifier != getpid() { target = f }
        m.text = ""; m.status = ""; m.phase = .idle; bar.show(key: true)
        Task { await ollama.warm() }
    }
    func begin(_ request: String) {
        guard job == nil else { return }
        guard AXIsProcessTrusted() else { bar.close(); openSetup(); return }
        guard let t = target ?? NSWorkspace.shared.frontmostApplication, t.processIdentifier != getpid() else { finish(.failed, "Click the app you want me to use, then try again."); return }
        m.request = request; m.status = "Starting"; m.began = Date(); m.phase = .working; paused = false
        bar.panel.resignKey(); bar.show(key: false)
        let world = Mac(target: t, brain: Brain(ollama)); world.lastTouch = { [weak self] in self?.lastTouch ?? .distantPast }
        world.tapped = { [weak self] in self?.mouse.tap() }
        world.aimed = { [weak self] in self?.mouse.go(to: $0, label: $1) }
        mac = world
        job = Task {
            let agent = Agent(brain: Brain(ollama), world: world, face: self)
            do {
                if let p = await ollama.problem() { throw Stopped(p) }
                let said = try await agent.run(request); job = nil; finish(.done, said.prefix(1).uppercased() + said.dropFirst())
            } catch let s as Stopped { job = nil; finish(.failed, s.why + soFar(agent)) }
            catch { job = nil; finish(.failed, "Stopped." + soFar(agent)) }
        }
    }
    private func soFar(_ a: Agent) -> String { a.log.isEmpty ? "" : "\nDone so far: " + a.log.suffix(4).joined(separator: ", ") + "." }
    private func finish(_ p: Phase, _ s: String) {
        m.phase = p; m.status = s; mouse.model.mood = p == .failed ? .stopped : .ready; mouse.leave(); target = mac?.target ?? target; mac = nil
        bar.show(key: false); bar.close(after: p == .done ? 3 : 9)
    }

    // MARK: Face

    func status(_ s: String) { if !paused { m.status = s; m.phase = .working }; mouse.model.mood = s.hasPrefix("Thinking") ? .thinking : .ready }
    func aim(_ e: Element?, _ label: String) { if let e, e.frame.width > 0 { mouse.go(to: CGPoint(x: e.frame.midX, y: e.frame.midY), label: label) } }
    func confirm(_ q: String) async throws -> Bool {
        try await checkpoint(); m.status = q; m.phase = .confirm; mouse.model.mood = .asking; bar.show(key: false); NSSound(named: "Tink")?.play()
        let a = try await withCheckedThrowingContinuation { yes = $0 }
        m.phase = .working; mouse.model.mood = .ready; return a
    }
    func ask(_ q: String) async throws -> String? {
        try await checkpoint(); m.text = ""; m.status = q; m.phase = .ask; mouse.model.mood = .asking; bar.show(key: true); NSSound(named: "Tink")?.play()
        let a = try await withCheckedThrowingContinuation { reply = $0 }
        m.phase = .working; mouse.model.mood = .ready; bar.panel.resignKey(); return a
    }
    func checkpoint() async throws {
        try Task.checkCancellation()
        while paused { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// Opening Haskap again brings Setup to the space you're in.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { openSetup(); return false }

    @objc func openSetup() {
        if setupWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(m: setup)))
            w.title = "Haskap Setup"; w.styleMask = [.titled, .closable, .fullSizeContentView]; w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
            w.backgroundColor = NSColor(Color.panel); w.isReleasedWhenClosed = false; w.collectionBehavior = [.moveToActiveSpace]; w.center(); setupWindow = w
        }
        NSApp.activate(); setupWindow?.makeKeyAndOrderFront(nil)
    }
}
