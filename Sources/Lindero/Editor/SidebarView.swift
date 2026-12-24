import AppKit
import LinderoCore
import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Bindable var model: AppModel
    @State private var pendingImport: Profile?

    var body: some View {
        List(selection: selection) {
            ForEach(model.configuration.profiles.filter(\.isGlobal)) { row($0) }
            Section("Applications") {
                ForEach(model.configuration.profiles.filter { !$0.isGlobal }) { row($0) }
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
            Button("Export…") { export(profile) }
            if !profile.isGlobal {
                Divider()
                Button("Delete", role: .destructive) { model.deleteProfile(profile.id) }
            }
        }
    }

    private var footer: some View {
        HStack {
            Menu {
                Section("Open Applications") {
                    ForEach(runningApplications, id: \.bundleIdentifier) { application in
                        Button(application.localizedName ?? "") { add(application) }
                    }
                }
                Button("Choose Application…") { chooseApplication() }
            } label: {
                Label("Add Profile", systemImage: "plus").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .help("Add a profile for an application")

            Spacer()

            Menu {
                Button("Import Profile…") { chooseImport() }
                Button("Export Profile…") { model.selectedProfile.map(export) }
            } label: {
                Label("Import or Export", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .help("Import or export profiles")
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
    }

    // MARK: Actions

    private var runningApplications: [NSRunningApplication] {
        let known = Set(model.configuration.profiles.compactMap(\.bundleIdentifier))
        return NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                && $0.bundleIdentifier.map { !known.contains($0) } ?? false
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    private func add(_ application: NSRunningApplication) {
        guard let identifier = application.bundleIdentifier else { return }
        model.addProfile(
            bundleIdentifier: identifier, name: application.localizedName ?? identifier)
    }

    private func chooseApplication() {
        guard let identifier = ApplicationPanel.choose() else { return }
        model.addProfile(
            bundleIdentifier: identifier, name: InstalledApplication.name(identifier))
    }

    private func export(_ profile: Profile) {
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
