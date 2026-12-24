import AppKit
import HaskapCore
import SwiftUI

let args = CommandLine.arguments
func save<V: View>(_ v: V, _ path: String, _ scale: CGFloat = 2) {
    MainActor.assumeIsolated {
        let r = ImageRenderer(content: v); r.scale = scale
        if let i = r.cgImage { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    }
}
if let i = args.firstIndex(of: "--icon"), args.count > i + 1 {
    // Draws the app icon at one size. Used by scripts/build.sh.
    save(ZStack { RoundedRectangle(cornerRadius: 184, style: .continuous).fill(LinearGradient(colors: [Color(0xF7F1E1), Color(0xE3DCEF)], startPoint: .top, endPoint: .bottom)).frame(width: 824, height: 824)
        BerryMark(size: 490).offset(x: 10, y: 10) }.frame(width: 1024, height: 1024), args[i + 1], 1)
    exit(0)
}
if args.contains("--status") {
    let p = await Ollama().problem()
    print("models:", p ?? "ready"); print("accessibility:", AXIsProcessTrusted(), "screen:", Sight.allowed, "voice:", Voice.allowed); exit(0)
}
if args.contains("--look"), let front = NSWorkspace.shared.frontmostApplication {
    // Reads the real screen without touching it. Prints counts, never what your windows say.
    let mac = Mac(target: front, brain: Brain(Ollama()))
    do {
        var t = Date(); let s = try await mac.look()
        print("front window: \(s.elements.count) controls, \(s.elements.filter { !$0.isNamed }.count) unnamed, \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        t = Date(); let more = try await mac.around(), ms = Int(Date().timeIntervalSince(t) * 1000)
        let bar = more.filter { $0.place?.hasPrefix("the menu bar") == true }, dock = more.filter { $0.place == "the Dock" }
        print("elsewhere: \(more.count - bar.count - dock.count) in \(Set(more.compactMap(\.place)).subtracting(["the Dock"]).filter { !$0.hasPrefix("the menu bar") }.count) other apps, \(bar.count) menu bar icons, \(dock.count) Dock items, \(ms) ms")
        print("wifi icon:", bar.contains { $0.label.lowercased().replacingOccurrences(of: "‑", with: "").replacingOccurrences(of: "-", with: "").contains("wifi") }, " bin:", dock.contains { ["bin", "trash"].contains($0.label.lowercased()) })
        for q in args.drop(while: { $0 != "--look" }).dropFirst() { print("“\(q)” means:", Rules.instant(q, app: mac.installed).map { "\($0)" } ?? "no rule, ask the models") }
    } catch { print("couldn't look: \(error)") }
    exit(0)
}
let app = NSApplication.shared
if args.contains("--selftest") { SelfTest.run(shots: args.last!) }
let me = Haskap()
app.delegate = me; app.setActivationPolicy(.accessory); app.run()
