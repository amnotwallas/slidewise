import AppKit
import Combine
import SlidewiseCore
import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Bindable var model: AppModel
    @State private var pendingImport: Profile?

    var body: some View {
        List(selection: selection) {
            ForEach(model.profileList.filter(\.isGlobal)) { row($0) }
            Section("Applications") {
                ForEach(model.profileList.filter { !$0.isGlobal }) { row($0) }
            }
        }
        .safeAreaInset(edge: .bottom) { footer }
        .confirmationDialog(
            "Import “\(pendingImport?.displayName ?? "")”?",
            isPresented: Binding(
                get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
            presenting: pendingImport
        ) { profile in
            Button(
                model.existingProfile(for: profile) == nil
                    ? String(localized: "Import") : String(localized: "Replace")
            ) { model.install(profile) }
        } message: { profile in
            if model.existingProfile(for: profile) == nil {
                Text(
                    "Its zones can press shortcuts and open applications. Import only files you trust."
                )
            } else {
                Text(
                    "This replaces the current zones of that profile. Its zones can press shortcuts and open applications. Import only files you trust."
                )
            }
        }
    }

    // A list may clear its selection; the editor always needs a profile.
    private var selection: Binding<Profile.ID?> {
        Binding(
            get: { model.selectedProfileID },
            set: { if let id = $0 { model.selectedProfileID = id } })
    }

    private func row(_ profile: Profile) -> some View {
        Label {
            HStack {
                Text(profile.displayName)
                if !profile.isEnabled {
                    Spacer()
                    Text("Off").foregroundStyle(.secondary)
                }
            }
        } icon: {
            if let icon = profile.bundleIdentifier.flatMap(InstalledApplication.icon) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            } else {
                Image(systemName: profile.isGlobal ? "globe" : "app.dashed")
            }
        }
        .tag(profile.id)
        .contextMenu {
            Button(profile.isEnabled ? "Disable" : "Enable") {
                model.setProfile(profile.id, enabled: !profile.isEnabled)
            }
            Button("Export…") { export(profile.id) }
            if !profile.isGlobal {
                Divider()
                Button("Delete", role: .destructive) { model.deleteProfile(profile.id) }
            }
        }
    }

    private var footer: some View {
        HStack {
            Menu {
                Section("Open Applications") { OpenApplications(model: model) }
                Button("Choose Application…") { chooseApplication() }
            } label: {
                Label("Add Profile", systemImage: "plus").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add a profile for an application")

            Spacer()

            Menu {
                Button("Import Profile…") { chooseImport() }
                Button("Export Profile…") { export(model.selectedProfileID) }
            } label: {
                Label("Import or Export", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Import or export profiles")
        }
        .menuStyle(.borderlessButton)
        .padding(10)
    }

    // MARK: Actions

    private func chooseApplication() {
        guard let identifier = ApplicationPanel.choose() else { return }
        model.addProfile(
            bundleIdentifier: identifier, name: InstalledApplication.name(identifier))
    }

    private func export(_ id: Profile.ID) {
        guard let profile = model.configuration.profiles.first(where: { $0.id == id }) else {
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(profile.displayName).json"
        if panel.runModal() == .OK, let url = panel.url { model.exportProfile(profile, to: url) }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            pendingImport = model.readProfile(from: url)
        }
    }
}

/// Open applications that have no profile yet. Listing them takes several
/// milliseconds, so it happens only when one opens or quits.
private struct OpenApplications: View {
    let model: AppModel
    @State private var applications = Self.current()

    var body: some View {
        let known = Set(model.profileList.compactMap(\.bundleIdentifier))
        ForEach(applications.filter { !known.contains($0.identifier) }, id: \.identifier) {
            application in
            Button(application.name) {
                model.addProfile(bundleIdentifier: application.identifier, name: application.name)
            }
        }
        .onReceive(changes) { _ in applications = Self.current() }
    }

    private var changes: some Publisher<Notification, Never> {
        let center = NSWorkspace.shared.notificationCenter
        return center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
    }

    private static func current() -> [(identifier: String, name: String)] {
        NSWorkspace.shared.runningApplications.compactMap { application in
            guard application.activationPolicy == .regular,
                let identifier = application.bundleIdentifier,
                identifier != Bundle.main.bundleIdentifier
            else { return nil }
            return (identifier, application.localizedName ?? identifier)
        }.sorted { $0.name < $1.name }
    }
}

@MainActor
enum ApplicationPanel {
    /// Returns the bundle identifier of the chosen application.
    static func choose() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}
