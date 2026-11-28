import AppKit
import SwiftUI
import Combine

/// Size of the camera notch (or a stand-in tab on screens without one).
final class NotchGeometry: ObservableObject {
    @Published var width: CGFloat = 0
    @Published var height: CGFloat = 32
    @Published var hasNotch = false

    func update(for screen: NSScreen) {
        let inset = screen.safeAreaInsets.top
        if inset > 0 {
            let left = screen.auxiliaryTopLeftArea?.width ?? 0
            let right = screen.auxiliaryTopRightArea?.width ?? 0
            hasNotch = true
            width = max(0, screen.frame.width - left - right)
            height = inset
        } else {
            hasNotch = false
            width = 0
            // Sit in the menu bar's height so it reads as part of the top edge.
            height = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        }
    }
}

/// A borderless panel that may sit over the menu bar / notch area.
private final class TopEdgePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows Murmur growing out of the camera notch while you dictate.
@MainActor
final class OverlayController {
    private let panel: NSPanel
    private let geometry = NotchGeometry()
    private var cancellable: AnyCancellable?
    private weak var state: DictationState?
    static let panelSize = NSSize(width: 480, height: 100)

    init(state: DictationState) {
        self.state = state
        panel = TopEdgePanel(contentRect: NSRect(origin: .zero, size: Self.panelSize),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: NotchOverlayView(geometry: geometry).environmentObject(state))

        cancellable = state.$phase.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] phase in
            self?.update(for: phase)
        }
    }

    private func update(for phase: DictationState.Phase) {
        if phase == .idle {
            // Let the collapse animation finish, then get out of the way.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, self.state?.phase == .idle else { return }
                self.panel.orderOut(nil)
            }
            return
        }
        guard !panel.isVisible, let screen = Self.targetScreen() else { return }
        geometry.update(for: screen)
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - Self.panelSize.width / 2, y: f.maxY - Self.panelSize.height,
                              width: Self.panelSize.width, height: Self.panelSize.height), display: false)
        panel.orderFrontRegardless()
    }

    /// The screen you're working on: the one under the mouse.
    private static func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }
}

// MARK: - Views

enum IslandColors {
    static let mint = Color(red: 0.50, green: 0.86, blue: 0.70)
    static let teal = Color(red: 0.33, green: 0.78, blue: 0.88)
    static let violet = Color(red: 0.66, green: 0.58, blue: 0.98)
    static let coral = Color(red: 1.0, green: 0.42, blue: 0.38)
    static let gradient = LinearGradient(colors: [mint, teal, violet], startPoint: .leading, endPoint: .trailing)
}

extension View {
    /// Paints one continuous gradient through all the (white) shapes in this view.
    func overlayingGradient() -> some View {
        IslandColors.gradient.mask(self)
    }
}

/// The notch grows slightly wider and a slim band drops out of it, holding the waveform.
/// On screens without a notch it's a small tab hanging from the top edge.
struct NotchOverlayView: View {
    @EnvironmentObject var state: DictationState
    @ObservedObject var geometry: NotchGeometry

    private var active: Bool { state.phase != .idle }
    private var notice: String? { if case .notice(let m) = state.phase { return m }; return nil }

    /// How far the island widens either side of the notch.
    private let flare: CGFloat = 8
    private let ear: CGFloat = 6
    /// Depth of the band below the notch.
    private let band: CGFloat = 24
    /// Island width on screens without a notch.
    private let minWidth: CGFloat = 170

    var body: some View {
        let base = max(geometry.width, active ? minWidth : 0)
        let w = base + (active ? flare * 2 : 0)
        let h = geometry.height + (active ? band : 0)

        ZStack(alignment: .top) {
            // Coloured glow that swells with your voice.
            Capsule()
                .fill(IslandColors.gradient)
                .frame(width: max(0, w - 40), height: 14)
                .blur(radius: 12)
                .opacity(state.phase == .listening ? 0.25 + 0.5 * Double(state.level) : (active ? 0.25 : 0))
                .offset(y: h - 8)

            IslandShape(ear: ear, radius: active ? 14 : 9)
                .fill(Color.black)
                .frame(width: w + ear * 2, height: h)
                .overlay(
                    IslandShape(ear: ear, radius: active ? 14 : 9)
                        .stroke(IslandColors.gradient.opacity(active ? 0.35 : 0), lineWidth: 1)
                        .mask(LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom))
                )

            Group {
                if let notice {
                    Text(notice)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Waveform(levels: state.levelHistory, transcribing: state.phase == .transcribing)
                }
            }
            .frame(width: max(0, w - 36), height: band - 8)
            .padding(.top, geometry.height + 1)
            .opacity(active ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(active ? 1 : 0)
        .animation(.spring(response: 0.36, dampingFraction: 0.8), value: state.phase)
    }
}

/// Notch silhouette: flush with the top edge, concave "ears" at the top corners,
/// rounded bottom corners — so it looks like the notch itself is growing.
struct IslandShape: Shape {
    var ear: CGFloat
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, e = ear
        let r = min(radius, (w - 2 * e) / 2, h / 2)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: e, y: e), control: CGPoint(x: e, y: 0))
        p.addLine(to: CGPoint(x: e, y: h - r))
        p.addQuadCurve(to: CGPoint(x: e + r, y: h), control: CGPoint(x: e, y: h))
        p.addLine(to: CGPoint(x: w - e - r, y: h))
        p.addQuadCurve(to: CGPoint(x: w - e, y: h - r), control: CGPoint(x: w - e, y: h))
        p.addLine(to: CGPoint(x: w - e, y: e))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - e, y: 0))
        p.closeSubpath()
        return p
    }
}

/// A waveform that's always gently moving, and comes alive with your voice.
/// Newest audio is on the right; colour runs mint → teal → violet.
/// While transcribing, it settles into a slow travelling wave.
private struct Waveform: View {
    var levels: [Float]
    var transcribing: Bool

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let n = levels.count
                let spacing: CGFloat = 2
                let barW = max(1.5, (geo.size.width - spacing * CGFloat(n - 1)) / CGFloat(n))
                HStack(alignment: .center, spacing: spacing) {
                    ForEach(0..<n, id: \.self) { i in
                        Capsule()
                            .frame(width: barW, height: max(2.5, geo.size.height * height(i, n, t)))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .foregroundStyle(.white)
                .overlayingGradient()
            }
        }
    }

    private func height(_ i: Int, _ n: Int, _ t: Double) -> CGFloat {
        let x = Double(i) / Double(n)
        // Edges taper so the pill's ends stay calm.
        let taper = sin(x * .pi) * 0.75 + 0.25
        // Ambient motion: two slow waves drifting across.
        let idle = 0.5 + 0.3 * sin(t * 3.2 - x * 10) + 0.2 * sin(t * 5.1 + x * 17)
        if transcribing {
            let sweep = (sin(t * 6 - x * 12) + 1) / 2
            return CGFloat(taper * (0.2 + 0.5 * sweep))
        }
        let voice = Double(levels[i]) * (0.75 + 0.25 * sin(t * 14 + Double(i) * 1.9))
        return CGFloat(taper * min(1, 0.16 + 0.22 * idle + voice))
    }
}
