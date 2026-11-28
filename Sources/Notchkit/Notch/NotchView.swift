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
                NotchShape(topRadius: flare, bottomRadius: look == .open ? 28 : (look == .event ? 20 : 12))
                    .fill(Color.black)
                    .shadow(color: .black.opacity(look == .open || look == .event ? 0.35 : 0), radius: 14, y: 6)

                switch look {
                case .open:
                    OpenNotchView(model: model)
                        .padding(.horizontal, flare + 8)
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
            // On a real notch the idle shape is invisible against the hardware; elsewhere hide it.
            .opacity((look == .idle && !model.hasNotch) || model.suppressed ? 0 : 1)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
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

        VStack(spacing: 14) {
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(tabs) { feature in
                        TabButton(feature: feature, selected: current?.id == feature.id, iconOnly: true) {
                            model.selectedID = feature.id
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Color.clear.frame(width: model.hasNotch ? model.notchSize.width : 0)

                HStack(spacing: 6) {
                    RoundButton(symbol: model.pinned ? "pin.fill" : "pin", label: model.pinned ? "Unpin" : "Keep open") {
                        model.pinned.toggle()
                    }
                    RoundButton(symbol: "gearshape", label: "Settings") { model.onOpenSettings(nil) }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: model.notchSize.height)
            .padding(.bottom, NotchModel.headerGap - 14)

            // The open tab's name and what it's for.
            if let current {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(current.name).font(.system(size: 13, weight: .semibold))
                    Text(current.summary).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: NotchModel.headerHeight)
                .padding(.horizontal, 6)
                .padding(.bottom, NotchModel.headerGap - 14)
            }

            Group {
                if let current {
                    current.content()
                } else {
                    Text("Turn on a feature in Settings").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: NotchModel.contentHeight)
        }
        .padding(.bottom, 18)
        .modifier(FileDrop(model: model))
    }
}

/// Sends files dropped anywhere on the open notch to the feature that takes drops.
/// Skipped in `--snapshot` renders, which can't draw drop targets.
private struct FileDrop: ViewModifier {
    let model: NotchModel

    func body(content: Content) -> some View {
        if NotchModel.rendering {
            content
        } else {
            content.onDrop(of: [.fileURL], isTargeted: nil) { providers in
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
    let iconOnly: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: feature.symbol).font(.system(size: 12, weight: .semibold))
                if !iconOnly { Text(feature.name).font(.system(size: 12.5, weight: .medium)) }
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.6))
            .background(Capsule().fill(selected ? Color.white.opacity(0.16) : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(feature.name)
        .accessibilityLabel(feature.name)
    }
}

struct RoundButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.12)))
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
            .foregroundStyle(primary ? Color.black : Color.white)
            .background(Capsule().fill(primary ? Color.white : Color.white.opacity(0.14)))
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
            Circle().stroke(Color.white.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
    }
}
