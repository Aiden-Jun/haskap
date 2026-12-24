import AppKit
import SwiftUI

enum Phase: Equatable { case idle, listening, working, paused, confirm, ask, done, failed }

@MainActor final class BarModel: ObservableObject {
    @Published var phase = Phase.idle
    @Published var text = ""
    @Published var status = ""
    @Published var request = ""
    @Published var began = Date()
    @Published var focus = 0
    var submit: (String) -> Void = { _ in }, stop: () -> Void = {}, resume: () -> Void = {}, answer: (Bool) -> Void = { _ in }, reply: (String) -> Void = { _ in }
}

struct Pill: ButtonStyle {
    var fill = Color.white.opacity(0.10), ink = Color.cream
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(ink).padding(.horizontal, 13).padding(.vertical, 6)
            .background(fill.opacity(c.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
    }
}

struct BarView: View {
    @ObservedObject var m: BarModel
    @FocusState private var typing: Bool
    var mood: Mood { switch m.phase { case .confirm, .ask, .paused: .asking; case .failed: .stopped; case .working, .listening: .thinking; default: .ready } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 13) {
                BerryMark(size: 25, mood: mood)
                switch m.phase {
                case .idle, .ask:
                    TextField("", text: $m.text, prompt: Text(m.phase == .ask ? "Your answer" : "What should I do?").foregroundStyle(Color.haze))
                        .textFieldStyle(.plain).font(.system(size: 18)).foregroundStyle(Color.cream).focused($typing)
                        .onSubmit { let t = m.text.trimmingCharacters(in: .whitespaces); if !t.isEmpty { m.phase == .ask ? m.reply(t) : m.submit(t) } }
                case .listening:
                    Text(m.text.isEmpty ? "Listening" : m.text).font(.system(size: 18)).foregroundStyle(m.text.isEmpty ? Color.haze : .cream).lineLimit(2)
                default:
                    Text(m.request).font(.system(size: 16)).foregroundStyle(Color.cream).lineLimit(2)
                }
                Spacer(minLength: 8)
                switch m.phase {
                case .working, .paused:
                    TimelineView(.periodic(from: m.began, by: 1)) { t in Text("\(max(0, Int(t.date.timeIntervalSince(m.began))))s").font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.haze) }
                    if m.phase == .paused { Button("Resume", action: m.resume).buttonStyle(Pill(fill: .amber, ink: .ink)) }
                    Button("Stop", action: m.stop).buttonStyle(Pill())
                case .confirm, .ask: Button("Stop", action: m.stop).buttonStyle(Pill())
                case .idle: Text("Hold ⌥Space to talk").font(.system(size: 12)).foregroundStyle(Color.haze)
                default: EmptyView()
                }
            }
            if !m.status.isEmpty, m.phase != .idle, m.phase != .listening {
                HStack(alignment: .bottom, spacing: 9) {
                    Text(m.status).font(.system(size: 14)).foregroundStyle(m.phase == .confirm || m.phase == .ask || m.phase == .failed ? Color.cream : .haze)
                        .fixedSize(horizontal: false, vertical: true).lineLimit(9)
                    Spacer(minLength: 8)
                    if m.phase == .confirm {
                        Button("No") { m.answer(false) }.buttonStyle(Pill())
                        Button("Yes, do it") { m.answer(true) }.buttonStyle(Pill(fill: .amber, ink: .ink))
                    }
                }.padding(.leading, 41)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 15).frame(width: 580, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(m.phase == .confirm || m.phase == .ask ? Color.amber.opacity(0.8) : .white.opacity(0.10)))
        .onChange(of: m.focus, initial: true) { typing = true }
    }
}

final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }

@MainActor final class Bar {
    let model = BarModel(), panel: KeyPanel
    private var hide: Task<Void, Never>?
    init() {
        panel = KeyPanel(contentRect: CGRect(x: 0, y: 0, width: 580, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.isMovableByWindowBackground = true
        let h = NSHostingController(rootView: BarView(m: model)); h.sizingOptions = [.preferredContentSize]; panel.contentViewController = h
    }
    var visible: Bool { panel.isVisible }
    func show(key: Bool) {
        hide?.cancel()
        if !panel.isVisible {
            let s = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
            panel.layoutIfNeeded(); panel.setFrameTopLeftPoint(CGPoint(x: s.midX - 290, y: s.maxY - s.height * 0.12))
        }
        if key { panel.makeKeyAndOrderFront(nil); model.focus += 1 } else { panel.orderFrontRegardless() }
    }
    func close(after s: Double = 0) {
        hide?.cancel()
        if s == 0 { panel.orderOut(nil); return }
        hide = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { panel.orderOut(nil) } }
    }
}
