import AppKit
import ServiceManagement
import SwiftUI

final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: AppSettings
    private let registry: FeatureRegistry
    private let nav = SettingsNav()

    init(settings: AppSettings, registry: FeatureRegistry) {
        self.settings = settings
        self.registry = registry
    }

    func show(page: String? = nil) {
        if let page { nav.page = page }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
                             styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Toolbox Settings"
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .aqua)
            w.contentView = NSHostingView(rootView: SettingsView(settings: settings, registry: registry, nav: nav))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

final class SettingsNav: ObservableObject {
    @Published var page: String? = "features"
}

/// Holds the login-item switch; SMAppService is the source of truth.
final class LoginItem: ObservableObject {
    @Published var error: String?
    @Published var enabled: Bool = SMAppService.mainApp.status == .enabled {
        didSet {
            guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                error = nil
            } catch {
                self.error = "Couldn't change it: \(error.localizedDescription). Install the app in /Applications first."
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: FeatureRegistry
    @ObservedObject var nav: SettingsNav

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.page) {
                Label("General", systemImage: "gearshape").tag("general")
                Label("Features", systemImage: "square.grid.2x2").tag("features")
                Section("Features") {
                    ForEach(registry.ordered) { feature in
                        Label {
                            Text(feature.name).foregroundStyle(registry.isEnabled(feature) ? .primary : .secondary)
                        } icon: {
                            FeatureIcon(feature: feature, size: 18)
                        }
                        .tag(feature.id)
                    }
                }
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var detail: some View {
        switch nav.page {
        case "general":
            GeneralPage(settings: settings)
        case "features", nil:
            FeaturesPage(registry: registry)
        case let id?:
            if let feature = registry.all.first(where: { $0.id == id }) {
                FeaturePage(feature: feature, registry: registry)
            }
        }
    }
}

struct FeatureIcon: View {
    let feature: Feature
    let size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26)
            .fill(feature.tint)
            .frame(width: size, height: size)
            .overlay(Image(systemName: feature.symbol)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

private struct PageHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 22, weight: .semibold))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28)
        .padding(.top, 24)
    }
}

private struct GeneralPage: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var login = LoginItem()
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "General", subtitle: "How the notch behaves for every feature.")
            Form {
                Section {
                    Picker("Open the notch on", selection: $settings.openOnHover) {
                        Text("Hover").tag(true)
                        Text("Click").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Picker("Show on", selection: $settings.displayMode) {
                        ForEach(DisplayMode.allCases) { Text($0.label).tag($0) }
                    }
                    Text("Screens without a notch get a pill at the top centre instead.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section {
                    Picker("Appearance", selection: $settings.appearance) {
                        ForEach(NotchAppearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text("Dark blends with the camera notch. Light is white; Frosted is the menu bar's frosted glass. In both the black notch shows in the middle of the pill.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Launch at login", isOn: $login.enabled)
                    if let error = login.error {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                }
                Section {
                    Toggle("Check for updates automatically", isOn: $updater.checksAutomatically)
                        .disabled(!updater.isAvailable)
                    HStack {
                        Text("Version \(updater.version)").foregroundStyle(.secondary)
                        Spacer()
                        Button("Check for Updates…") { updater.checkForUpdates() }
                            .disabled(!updater.canCheck)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct FeaturesPage: View {
    @ObservedObject var registry: FeatureRegistry

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Features",
                       subtitle: "Turn features on or off. Drag to reorder: the order sets the tabs and who gets the closed notch first.")
            List {
                ForEach(registry.ordered) { feature in
                    FeatureRow(feature: feature, registry: registry)
                }
                .onMove { registry.move(from: $0, to: $1) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 16)

            Text("New features appear here as they’re added.")
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
        }
    }
}

private struct FeatureRow: View {
    let feature: Feature
    @ObservedObject var registry: FeatureRegistry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityLabel("Drag to reorder")
            FeatureIcon(feature: feature, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.name).font(.system(size: 14, weight: .semibold))
                Text(feature.summary).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Text(feature.closedBehaviour).font(.system(size: 11)).foregroundStyle(.secondary)
            Toggle("", isOn: Binding(get: { registry.isEnabled(feature) },
                                     set: { registry.setEnabled(feature, $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel("\(feature.name) enabled")
        }
        .padding(.vertical, 6)
    }
}

private struct FeaturePage: View {
    let feature: Feature
    @ObservedObject var registry: FeatureRegistry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                PageHeader(title: feature.name, subtitle: feature.summary)
                Spacer()
                Toggle("On", isOn: Binding(get: { registry.isEnabled(feature) },
                                           set: { registry.setEnabled(feature, $0) }))
                    .toggleStyle(.switch)
                    .padding(.top, 28)
                    .padding(.trailing, 28)
            }
            if let view = feature.settingsView() {
                view
            } else {
                Text("No settings yet.").foregroundStyle(.secondary).padding(28)
            }
        }
    }
}
