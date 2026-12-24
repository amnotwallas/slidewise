import AppKit
import SlidewiseCore
import SwiftUI

/// A small, click-through panel that shows the level being changed. Only used
/// without the Accessibility permission; with it, macOS shows its own notice.
@MainActor
final class LevelIndicator {
    enum Level: Equatable, Sendable {
        case volume(Float)
        case brightness(Float)
    }

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ level: Level) {
        let panel = panel ?? makePanel()
        self.panel = panel
        (panel.contentView as? NSHostingView<LevelView>)?.rootView = LevelView(level: level)
        if !panel.isVisible, let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(
                NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + 48))
            panel.orderFrontRegardless()
        }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            self.panel = nil
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 48),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: LevelView(level: .volume(0)))
        return panel
    }
}

struct LevelView: View {
    let level: LevelIndicator.Level

    private var value: Double {
        switch level {
        case .volume(let value), .brightness(let value): Double(value)
        }
    }

    private var symbol: String {
        switch level {
        case .volume(let value): value > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill"
        case .brightness: "sun.max.fill"
        }
    }

    private var kind: Action.Kind {
        if case .brightness = level { .brightness } else { .volume }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(kind.color)
                .frame(width: 22)
            Capsule()
                .fill(.quaternary)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule().fill(kind.color)
                            .frame(width: max(geometry.size.width * value, 6))
                    }
                }
                .frame(height: 6)
            Text(value.formatted(.percent.precision(.fractionLength(0))))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .frame(width: 42, alignment: .trailing)
        }
        .animation(.snappy(duration: 0.15), value: value)
        .padding(.horizontal, 18)
        .frame(width: 260, height: 48)
        .background(GlassBackground(cornerRadius: 24, blending: .behindWindow))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.title)
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}
