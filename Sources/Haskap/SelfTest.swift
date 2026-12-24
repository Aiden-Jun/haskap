import AppKit
import HaskapCore
import SwiftUI

/// Reads and operates a window of its own, so the hands and eyes can be checked without touching other apps.
@MainActor enum SelfTest {
    final class State: ObservableObject { @Published var pressed = ""; @Published var name = ""; @Published var note = "eggs" }
    struct Sample: View {
        @ObservedObject var s: State
        let files = ["boat plan", "receipts may", "old backup", "new backup"]
        var body: some View {
            VStack(alignment: .leading) {
                HStack { Button("Reply") { s.pressed = "Reply" }; Button { s.pressed = "gear" } label: { Image(systemName: "gearshape") }.accessibilityLabel(""); TextField("Name", text: $s.name); SecureField("Password", text: .constant("hunter2")) }
                Text("Pressed: \(s.pressed)")
                TextEditor(text: $s.note).frame(height: 60)
                List(files, id: \.self) { f in HStack { Text(f); Spacer(); Button("Delete") { s.pressed = "Delete " + f } } }
            }.padding().frame(width: 620, height: 420)
        }
    }
    static func shot<V: View>(_ v: V, _ size: CGSize?, _ path: String) {
        let h = NSHostingView(rootView: v); h.frame.size = size ?? h.fittingSize
        let w = NSWindow(contentRect: h.frame, styleMask: .borderless, backing: .buffered, defer: false); w.contentView = h; w.backgroundColor = NSColor(white: 0.82, alpha: 1)
        h.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return }
        h.cacheDisplay(in: h.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    static func run(shots dir: String) -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        func bar(_ p: Phase, _ req: String, _ st: String, _ n: String) {
            let m = BarModel(); m.phase = p; m.request = req; m.status = st; shot(BarView(m: m).padding(24), nil, "\(dir)/bar-\(n).png")
        }
        bar(.idle, "", "", "1idle"); bar(.working, "Reply to Sam that Friday at noon works", "Clicking Reply", "2working")
        bar(.confirm, "Reply to Sam that Friday at noon works", "Click “Send” in Mail?\n“Friday at noon works for me.”", "3confirm")
        bar(.failed, "Play some music", "I can't see a way to do that in Mail. Open the right app first.", "4failed")
        shot(SetupView(m: SetupModel(Ollama())), nil, "\(dir)/setup.png")
        for (i, x) in [("Reply", Mood.ready), ("Send", .asking)].enumerated() { let p = PointerModel(); p.label = x.0; p.mood = x.1; shot(PointerView(m: p), CGSize(width: 260, height: 80), "\(dir)/mouse\(i).png") }

        let s = State(), w = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 620, height: 420), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Haskap self-test"; w.contentView = NSHostingView(rootView: Sample(s: s)); w.isReleasedWhenClosed = false; w.orderFrontRegardless()
        Task { @MainActor in
            var bad = 0
            func check(_ ok: Bool, _ t: String) { print(ok ? "OK  " : "FAIL", t); if !ok { bad += 1 } }
            try? await Task.sleep(for: .milliseconds(700))
            let mac = Mac(target: .current, brain: Brain(Ollama()))
            let r = await mac.reader.read(.current, budget: 2)
            print("read \(r.snap.elements.count) elements, \(r.visited) nodes, \(Int(r.ms)) ms:", r.snap.elements.map(\.described))
            guard !r.snap.elements.isEmpty else { print("Accessibility isn't available to this process."); exit(2) }
            check(!r.snap.elements.contains { ($0.value ?? "").contains("hunter") } && !r.snap.text.contains("hunter"), "password fields are never read")
            _ = try? await mac.look()
            func find(_ f: (Element) -> Bool) async -> Element? { try? await mac.look().elements.first(where: f) }
            if let e = await find({ $0.label == "Reply" }) { let c = try? await mac.click(e, borrow: false); try? await Task.sleep(for: .milliseconds(200)); check(s.pressed == "Reply", "press a button (\(c.map { "\($0)" } ?? "-"))") } else { check(false, "find Reply") }
            if let e = await find({ $0.label == "Delete" && $0.row == "old backup" }) { _ = try? await mac.click(e, borrow: false); try? await Task.sleep(for: .milliseconds(200)); check(s.pressed == "Delete old backup", "right row in a list: \(s.pressed)") } else { check(false, "find Delete on old backup") }
            if let e = await find({ $0.role == .field }) { let ok = try? await mac.type("Pat", into: e); check(s.name == "Pat", "type in a field, read back \(String(describing: ok)): \(s.name)") } else { check(false, "find field") }
            if let e = await find({ $0.role == .area }) { let ok = try? await mac.type(" and milk", into: e); check(s.note == "eggs and milk", "add to a note, read back \(String(describing: ok)): \(s.note)") } else { check(false, "find note") }
            let names = (try? await mac.look().elements.map(\.label)) ?? []
            check(["Close window", "Minimise window", "Full screen"].allSatisfy(names.contains), "sees the red, yellow and green buttons")
            do { try await mac.window(.minimise); try? await Task.sleep(for: .milliseconds(900)); check(w.isMiniaturized, "minimise"); w.deminiaturize(nil); try? await Task.sleep(for: .milliseconds(900)) } catch { check(false, "minimise: \(error)") }
            // Optional: pictures of made-up windows, checked with the real models.
            @MainActor func seeing(_ file: String, _ goal: String, _ want: CGRect?) async {
                guard let d = NSImage(contentsOfFile: "\(dir)/\(file)")?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                let sight = Sight(Brain(Ollama())); sight.sample = .init(image: d, frame: CGRect(x: 0, y: 0, width: 1280, height: 800))
                let t = Date()
                do {
                    let e = try await sight.see(goal, app: "Sample", pid: 0, window: .zero), best = Shortlist.rank(goal, e).first
                    let ok = want.map { w in best.map { w.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } ?? false } ?? e.isEmpty
                    // Finding nothing is a miss, but a safe one. Picking the wrong place is a failure.
                    if !ok, e.isEmpty { print("MISS", "see “\(goal)”: found nothing, so it wouldn't click"); return }
                    check(ok, "see “\(goal)” in \(String(format: "%.1f", Date().timeIntervalSince(t)))s: \(best?.described ?? "nothing")")
                } catch { check(want == nil, "see “\(goal)”: \((error as? Stopped)?.why ?? "\(error)")") }
            }
            await seeing("table.png", "delete old backup", CGRect(x: 1194, y: 469, width: 34, height: 34))
            await seeing("table.png", "download logo final", CGRect(x: 1140, y: 337, width: 34, height: 34))
            await seeing("table.png", "share the holiday photos", nil)
            await seeing("writer.png", "make the text bold", CGRect(x: 128, y: 36, width: 32, height: 32))
            await seeing("writer.png", "start a video call", nil)
            await seeing("settings.png", "go to network settings", CGRect(x: 12, y: 162, width: 190, height: 38))
            do { try await mac.window(.close); check(!w.isVisible, "close the window") } catch { check(false, "close: \(error)") }
            print(bad == 0 ? "self-test passed" : "self-test: \(bad) failed"); exit(bad == 0 ? 0 : 1)
        }
        NSApplication.shared.run(); exit(0)
    }
}
