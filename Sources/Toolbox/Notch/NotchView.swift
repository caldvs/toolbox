import SwiftUI
import UniformTypeIdentifiers

/// A notch silhouette: flat top that flares outward at the corners, rounded bottom.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let t = min(topRadius, w / 4), b = min(bottomRadius, h / 2, w / 4)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: t, y: t), control: CGPoint(x: t, y: 0))
        p.addLine(to: CGPoint(x: t, y: h - b))
        p.addQuadCurve(to: CGPoint(x: t + b, y: h), control: CGPoint(x: t, y: h))
        p.addLine(to: CGPoint(x: w - t - b, y: h))
        p.addQuadCurve(to: CGPoint(x: w - t, y: h - b), control: CGPoint(x: w - t, y: h))
        p.addLine(to: CGPoint(x: w - t, y: t))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - t, y: 0))
        p.closeSubpath()
        return p
    }
}

struct NotchRootView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let look = model.look
        let size = model.shapeSize
        let flare: CGFloat = look == .open ? 14 : 8

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                let shape = NotchShape(topRadius: flare, bottomRadius: look == .open ? 28 : (look == .event ? 20 : 12))
                if model.isFrosted && !NotchModel.rendering {
                    // Frosted: the menu bar's frosted material, so the notch reads as the menu bar pulled down.
                    // No outline; a soft shadow lifts it off the page.
                    shape.fill(Color.black.opacity(0.001))
                        .shadow(color: .black.opacity(look == .wings ? 0.1 : 0.16), radius: look == .wings ? 4 : 12, y: look == .wings ? 1 : 5)
                    FrostedGlass().clipShape(shape)
                } else {
                    shape
                        .fill(Color.notchSurface)
                        .overlay(shape.stroke(Color.black.opacity(model.isLight ? 0.1 : 0), lineWidth: 1))
                        .shadow(color: .black.opacity(look == .open || look == .event ? 0.35 : (model.isLight ? 0.18 : 0)),
                                radius: model.isLight && look == .wings ? 6 : 14, y: model.isLight && look == .wings ? 2 : 6)
                }

                switch look {
                case .open:
                    // The shape flares out by `flare` at the top corners; the inset is measured from the visible edge.
                    // A fixed frame, so no tab's content can push the notch wider.
                    OpenNotchView(model: model)
                        .frame(width: size.width - 2 * (flare + NotchModel.sideInset), height: size.height)
                        .transition(.opacity)
                case .event:
                    if let event = model.event {
                        SidesView(notchWidth: model.notchSize.width, left: event.left, right: event.right)
                            .padding(.horizontal, flare + 10)
                            .frame(height: size.height)
                            .transition(.opacity)
                    }
                case .wings:
                    WingsView(model: model)
                        .padding(.horizontal, flare + 8)
                        .frame(height: size.height)
                        .transition(.opacity)
                case .idle:
                    EmptyView()
                }
            }
            .frame(width: size.width, height: size.height)
            // A black idle shape is invisible against the hardware notch; otherwise hide it when idle.
            .opacity((look == .idle && (!model.hasNotch || model.isLight)) || model.suppressed ? 0 : 1)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.primary)
        .environment(\.colorScheme, model.isLight ? .light : .dark)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: look)
    }
}

/// Content either side of the notch, keeping the middle clear for the camera housing.
private struct SidesView: View {
    let notchWidth: CGFloat
    let left: AnyView
    let right: AnyView

    var body: some View {
        HStack(spacing: 0) {
            left.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: notchWidth)
            right.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

private struct WingsView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let live = model.live
        if live.count == 1 {
            let wing = live[0].splitWing()
            SidesView(notchWidth: model.notchSize.width, left: wing.left, right: wing.right)
        } else if live.count >= 2 {
            SidesView(notchWidth: model.notchSize.width, left: live[0].compact(), right: live[1].compact())
        }
    }
}

private struct OpenNotchView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let tabs = model.registry.active
        let current = model.currentTab

        // Tab names as words, split either side of the camera so the two sides take about the
        // same room: the split whose fuller side is narrowest (measured text widths). The right side
        // also holds pin and settings.
        let widths = tabs.map { TabButton.width(of: $0.tabName) }
        let buttons: CGFloat = 2 * 26 + 2
        let leftCount = (0...tabs.count).min { a, b in
            func gap(_ n: Int) -> CGFloat {
                max(widths.prefix(n).reduce(0, +), widths.dropFirst(n).reduce(0, +) + buttons)
            }
            return gap(a) < gap(b)
        } ?? (tabs.count + 1) / 2
        let leftTabs = Array(tabs.prefix(leftCount))
        let rightTabs = Array(tabs.dropFirst(leftCount))

        VStack(spacing: NotchModel.tabGap) {
            HStack(spacing: 0) {
                // Both groups hug the camera; pin and settings sit at the far right.
                HStack(spacing: 0) {
                    ForEach(leftTabs) { feature in
                        TabButton(feature: feature, selected: current?.id == feature.id) { model.selectedID = feature.id }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)

                Color.clear.frame(width: (model.hasNotch ? model.notchSize.width : 16) + 4)

                HStack(spacing: 0) {
                    ForEach(rightTabs) { feature in
                        TabButton(feature: feature, selected: current?.id == feature.id) { model.selectedID = feature.id }
                    }
                    Spacer(minLength: 2)
                    RoundButton(symbol: model.pinned ? "pin.fill" : "pin", label: model.pinned ? "Unpin" : "Keep open", size: 26) {
                        model.pinned.toggle()
                    }
                    RoundButton(symbol: "gearshape", label: "Settings", size: 26) { model.onOpenSettings(nil) }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: model.notchSize.height)

            Group {
                if let current {
                    current.content()
                } else {
                    Text("Turn on a feature in Settings").font(.system(size: 13)).foregroundStyle(.primary.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: NotchModel.contentHeight)
        }
        .padding(.bottom, NotchModel.bottomMargin)
        .modifier(FileDrop(model: model))
    }
}

/// Sends files and links dropped anywhere on the open notch to the feature that takes drops.
/// Skipped in `--snapshot` renders, which can't draw drop targets.
private struct FileDrop: ViewModifier {
    let model: NotchModel

    func body(content: Content) -> some View {
        if NotchModel.rendering {
            content
        } else {
            content.onDrop(of: [.fileURL, .url, .html, .plainText], isTargeted: nil) { providers in
                guard let target = model.registry.active.first(where: \.acceptsDrops) else { return false }
                model.selectedID = target.id
                return target.handleDrop(providers)
            }
        }
    }
}

private struct TabButton: View {
    let feature: Feature
    let selected: Bool
    let action: () -> Void

    static let padding: CGFloat = 7

    /// The tab's width, for splitting the row either side of the camera.
    static func width(of name: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        return ceil((name as NSString).size(withAttributes: [.font: font]).width) + 2 * padding
    }

    var body: some View {
        Button(action: action) {
            Text(feature.tabName)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize()
                // Sized for the bold (selected) name, so selecting a tab never shifts the row.
                .frame(width: Self.width(of: feature.tabName))
                .frame(height: 26)
                .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.55))
                .background(Capsule().fill(selected ? Color.primary.opacity(0.14) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RoundButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 28
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: size, height: size)
                .background(Circle().fill(Color.primary.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// White-on-black pill button used inside feature views.
struct PillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .foregroundStyle(primary ? Color.notchSurface : Color.primary)
            .background(Capsule().fill(primary ? Color.primary : Color.primary.opacity(0.14)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat
    var tint: Color = .notchAccent

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
    }
}


/// Frosted glass like the menu bar: the desktop behind the window, blurred, with its colour coming through.
/// The stock light materials lay 60% white and a grey tone over the blur, which reads as flat grey, so the
/// view thins the white, drops the grey and saturates the blur (re-applied whenever AppKit rebuilds them).
struct FrostedGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = FrostedEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { (v as? FrostedEffectView)?.tune() }
}

final class FrostedEffectView: NSVisualEffectView {
    static var whiteOpacity: Float = 0.5   // of the material's 60% white, so about 30% white
    static var saturation: Double = 1.9

    override func layout() { super.layout(); tune() }
    override func updateLayer() { super.updateLayer(); tune() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); tune() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { self.tune() } }

    func tune() {
        guard let root = layer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        func walk(_ l: CALayer) {
            switch l.name {
            case "fill": l.opacity = Self.whiteOpacity
            case "tone": l.isHidden = true
            case "backdrop":
                if l.filters?.contains(where: { "\($0)".contains("colorSaturate") }) == true {
                    l.setValue(Self.saturation, forKeyPath: "filters.colorSaturate.inputAmount")
                }
            default: break
            }
            l.sublayers?.forEach(walk)
        }
        walk(root)
        CATransaction.commit()
    }
}
