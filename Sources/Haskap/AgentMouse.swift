import AppKit
import SwiftUI

@MainActor final class PointerModel: ObservableObject { @Published var label = ""; @Published var mood = Mood.ready; @Published var ripple = 0 }

struct PointerView: View {
    @ObservedObject var m: PointerModel
    @Environment(\.accessibilityReduceMotion) var still
    @State private var beat = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle().stroke(Color.bloom, lineWidth: 2).frame(width: 36, height: 36).position(x: 22, y: 22)
                .keyframeAnimator(initialValue: 1.0, trigger: m.ripple) { [never = m.ripple == 0] v, t in v.scaleEffect(0.3 + t, anchor: UnitPoint(x: 0.125, y: 0.275)).opacity(never ? 0 : 1 - t) } keyframes: { _ in
                    MoveKeyframe(0); LinearKeyframe(1, duration: still ? 0.01 : 0.4)
                }
            HStack(alignment: .bottom, spacing: 3) {
                BerryMark(size: 27, mood: m.mood).scaleEffect(m.mood == .thinking && beat && !still ? 1.09 : 1, anchor: .topLeading)
                    .animation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true), value: beat)
                if !m.label.isEmpty {
                    Text(m.label).font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(m.mood == .asking ? Color.ink : .cream)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(m.mood == .asking ? Color.amber : .panel, in: RoundedRectangle(cornerRadius: 7))
                }
            }.offset(x: 22, y: 22)
        }.frame(width: 260, height: 80, alignment: .topLeading).onAppear { beat = true }
    }
}

/// The agent's own pointer. It's a picture that never takes clicks; the person's mouse is separate.
@MainActor final class AgentMouse {
    let model = PointerModel()
    private let panel: NSPanel
    private var hide: Task<Void, Never>?
    init() {
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 260, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.ignoresMouseEvents = true
        panel.level = .screenSaver; panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.setAccessibilityElement(false)
        panel.contentView = NSHostingView(rootView: PointerView(m: model))
    }
    /// Accessibility measures from the top left of the main screen; windows measure from the bottom left.
    static func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y) }

    func go(to p: CGPoint, label: String) {
        hide?.cancel(); model.label = String(label.prefix(28))
        let q = Self.flip(p), o = CGPoint(x: q.x - 22, y: q.y - 58)
        if !panel.isVisible { let m = NSEvent.mouseLocation; panel.setFrameOrigin(CGPoint(x: m.x - 22, y: m.y - 58)); panel.alphaValue = 1; panel.orderFrontRegardless() }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { panel.setFrameOrigin(o); return }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.17; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            panel.animator().setFrame(CGRect(origin: o, size: panel.frame.size), display: true)
        }
    }
    func tap() { model.ripple += 1 }
    func leave(after s: Double = 1.2) {
        hide?.cancel()
        hide = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { panel.orderOut(nil); model.label = ""; model.mood = .ready } }
    }
}
