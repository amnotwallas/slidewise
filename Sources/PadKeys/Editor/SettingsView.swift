import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var opensAtLogin = false

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, value in
                        if value != model.opensAtLogin { model.opensAtLogin = value }
                        opensAtLogin = model.opensAtLogin
                    }
                Toggle("Show volume and brightness level", isOn: $model.preferences.showsLevelIndicator)
                Toggle(
                    "Ignore touches while typing", isOn: $model.preferences.ignoresTouchesWhileTyping)
            }
            Section {
                LabeledContent("Accessibility") {
                    if model.hasAccessibility {
                        Label("Allowed", systemImage: "checkmark.circle")
                    } else {
                        Button("Allow…") { model.requestAccessibility() }
                    }
                }
            } footer: {
                Text(
                    "Needed for shortcuts, clicks, media keys and windows, and to hold the pointer still during a slide. Volume, brightness and opening applications work without it."
                )
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .onAppear { opensAtLogin = model.opensAtLogin }
    }
}
