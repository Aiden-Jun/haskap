import AppKit
import HaskapCore
import SwiftUI

@MainActor final class SetupModel: ObservableObject {
    @Published var access = false
    @Published var screen = false
    @Published var voice = false
    @Published var models: String? = "Checking"
    let ollama: Ollama
    init(_ o: Ollama) { ollama = o }
    var ready: Bool { access && models == nil }
    func refresh() async { access = AXIsProcessTrusted(); screen = Sight.allowed; voice = Voice.allowed; models = await ollama.problem() }
}

struct SetupView: View {
    @ObservedObject var m: SetupModel
    func row(_ ok: Bool, _ title: String, _ why: String, _ button: String?, _ act: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle").font(.system(size: 17)).foregroundStyle(ok ? Color.leaf : .haze).accessibilityLabel(ok ? "Ready" : "Not ready")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.cream)
                Text(why).font(.system(size: 13)).foregroundStyle(Color.haze).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Spacer(minLength: 12)
            if !ok, let button { Button(button, action: act).buttonStyle(Pill(fill: .berry)) }
        }
    }
    static func pane(_ p: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(p)")!) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) { BerryMark(size: 34); Text(m.ready ? "Haskap is ready" : "Set up Haskap").font(.system(size: 21, weight: .semibold)).foregroundStyle(Color.cream) }
            row(m.models == nil, "Models", m.models ?? "Holo and d3.1-nano are ready, running on this Mac.", nil) {}
            row(m.access, "Accessibility", "Lets Haskap read windows, click and type.", "Allow") {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            row(m.screen, "Screen Recording", "Lets it look at icons and pictures. Images are never saved. Reopen Haskap after allowing.", "Allow") { if !CGRequestScreenCaptureAccess() { Self.pane("Privacy_ScreenCapture") } }
            row(m.voice, "Microphone and speech", "Lets you talk to it. Speech is recognised on this Mac.", "Allow") { Task { if await !Voice.permit() { Self.pane("Privacy_Microphone") }; await m.refresh() } }
            Text(m.ready ? "Press ⌥Space to type, or hold it to talk. Press Escape twice to stop." : "Only the first two are needed to start.").font(.system(size: 13)).foregroundStyle(Color.haze)
        }
        .padding(26).frame(width: 500, alignment: .leading).background(Color.panel)
        .task { while !Task.isCancelled { await m.refresh(); try? await Task.sleep(for: .seconds(2)) } }
    }
}
