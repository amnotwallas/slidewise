import AppKit
import SwiftUI

/// Explains what the Accessibility permission is for before macOS asks for it.
/// It closes by itself as soon as the permission is given.
struct PermissionView: View {
    let model: AppModel
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Slidewise needs your permission")
                    .font(.title2.weight(.semibold))
                Text("Turn on Slidewise in the Accessibility settings to:")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                reason(
                    "See the volume and brightness notices of macOS", "speaker.wave.2.fill", .blue)
                reason(
                    "Control media, tabs, shortcuts, clicks and windows", "playpause.fill", .pink)
                reason("Hold the pointer still while you slide", "cursorarrow", .orange)
            }
            Text("Already on? Remove Slidewise from the list and allow it again.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button(action: dismiss) { Text("Not Now").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    model.requestAccessibility()
                } label: {
                    Text("Allow…").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(width: 420)
    }

    private func reason(_ text: LocalizedStringKey, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
