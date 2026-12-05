import SwiftUI

/// Settings › Help › About — version, identity, credits.
struct SettingsAboutView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    private var accent: Color { themeManager.accentColor }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(uiImage: AppIconView.loadIcon(AppIconManager.shared.currentAlternateIconName))
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(AirShareBrand.displayName)
                            .font(.system(size: 18, weight: .semibold))
                        Text("v\(UpdateChecker.shared.currentVersion)")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                        Text(AirShareBrand.bundleID)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                LabeledContent("settings_about_domain".localized, value: AirShareBrand.domain)
                LabeledContent("settings_about_license".localized, value: AirShareBrand.licenseName)
                if let url = URL(string: "https://\(AirShareBrand.domain)") {
                    Link(destination: url) {
                        Label("settings_about_website".localized, systemImage: "safari")
                    }
                }
            } header: {
                Text("settings_about_identity".localized)
            }

            Section {
                Text(AirShareBrand.creditLine)
                    .font(.system(size: 13))
                Text(AirShareBrand.poweredLine)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } header: {
                Text("settings_about_credits".localized)
            } footer: {
                Text("settings_about_footer".localized)
                    .font(.caption)
            }
        }
        .listStyle(.insetGrouped)
        .tint(accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_about".localized)
        .navigationBarTitleDisplayMode(.inline)
    }
}
