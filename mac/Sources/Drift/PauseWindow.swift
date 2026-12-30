import AppKit
import SwiftUI

struct PauseContent { var title: String; var detail: String; var leave: String }

/// Covers every display. Leaving is always possible; carrying on unlocks after ten seconds.
@MainActor
final class PauseWindow {
    private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
    private var panels: [Panel] = []
    var isShowing: Bool { !panels.isEmpty }

    func show(_ content: PauseContent, leave: @escaping () -> Void) {
        guard panels.isEmpty else { return }
        let main = NSScreen.main
        for screen in NSScreen.screens {
            let p = Panel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.contentView = NSHostingView(rootView: PauseView(content: content, leave: { [weak self] in self?.close(); leave() }, stay: { [weak self] in self?.close() }))
            p.setFrame(screen.frame, display: true)
            p.orderFrontRegardless()
            if screen == main { p.makeKey() }
            panels.append(p)
        }
    }

    private func close() { panels.forEach { $0.close() }; panels = [] }
}

struct PauseView: View {
    var content: PauseContent
    var leave: () -> Void
    var stay: () -> Void
    @State private var left = 10
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            Text(content.title).font(.system(size: 52, weight: .semibold)).multilineTextAlignment(.center)
            Text(content.detail).font(.title2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(left > 0 ? "Keep Going (\(left))" : "Keep Going", action: stay)
                    .disabled(left > 0).monospacedDigit()
                Button(content.leave, action: leave).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.extraLarge).padding(.top, 24)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(clock) { _ in if left > 0 { left -= 1 } }
        .accessibilityAddTraits(.isModal)
    }
}
