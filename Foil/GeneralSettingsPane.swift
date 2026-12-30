import SwiftUI

/// The offscreen renderer provides inert bindings for system services.
struct GeneralSettingsPane: View {
    @Bindable var appState: AppState
    @Binding var launchAtLogin: Bool
    @Binding var notifications: Bool
    @Binding var automaticUpdates: Bool
    let canCheckForUpdates: Bool
    let checkForUpdates: () -> Void
    let version: String
    var showsTitle = true

    @Environment(\.foilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsTitle {
                Text("General")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 18)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    FoilThemePicker(preference: appState.theme)

                    section("Behavior") {
                        setting("Launch at Login", isOn: $launchAtLogin)
                            .accessibilityIdentifier("settings.launchAtLoginToggle")
                        rule
                        setting("Show Notifications", isOn: $notifications)
                            .accessibilityIdentifier("settings.notificationsToggle")
                        rule
                        setting("Sound effects", isOn: $appState.soundEffectsEnabled)
                            .accessibilityIdentifier("settings.soundEffectsToggle")
                        rule
                        setting("Show detailed recording status", isOn: $appState.showFloatingStatus)
                            .accessibilityIdentifier("settings.floatingStatusToggle")
                        rule
                        setting("Show indicator while idle", isOn: $appState.showIdleIndicator)
                            .accessibilityIdentifier("settings.idleIndicatorToggle")
                    }
                    Text("A recording indicator appears while you speak and while your transcript is processed. Errors and manual-paste instructions remain visible until dismissed.")
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    section("Updates") {
                        setting("Automatically check for updates", isOn: $automaticUpdates)
                        rule
                        HStack {
                            HStack {
                                Text("Version")
                                Text(version)
                                    .foregroundStyle(palette.secondary)
                                    .textSelection(.enabled)
                                    .accessibilityIdentifier("settings.general.versionRow")
                            }
                            Spacer()
                            Button(action: checkForUpdates) {
                                Text("Check for Updates…")
                                    .foregroundStyle(canCheckForUpdates ? palette.text : palette.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(palette.outline) }
                            }
                            .buttonStyle(.plain)
                            .disabled(!canCheckForUpdates)
                            .accessibilityIdentifier("settings.general.checkForUpdatesButton")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .foregroundStyle(palette.text)
        .tint(palette.finish == .brushed && !palette.flat ? Color(white: 0.40) : palette.controlTint)
        .toggleStyle(.switch)
        .background(palette.paper)
    }

    private func setting(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var rule: some View {
        palette.divider.frame(height: 1).accessibilityHidden(true)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 10, content: content)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.outline).allowsHitTesting(false) }
        }
    }
}
