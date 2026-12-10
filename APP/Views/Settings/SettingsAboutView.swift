import SwiftUI
import UIKit

/// Settings › Help › About — hero brand, credits, sponsors (matches AirShare About chrome).
struct SettingsAboutView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager

    private var accent: Color { themeManager.accentColor }
    private var iosVersion: String {
        UIDevice.current.systemVersion
    }

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    private struct Credit: Identifiable {
        let id: String
        let title: String
        let detail: String
        let assetImage: String?
        let systemImage: String?
        let url: URL?
    }

    private struct Sponsor: Identifiable {
        let id: String
        let name: String
        let color: Color
        let url: URL?
    }

    private var credits: [Credit] {
        [
            Credit(
                id: "mrzefv",
                title: "MRZefv",
                detail: "Built MSign. Sign anything, keep it local.",
                assetImage: "AppLogo",
                systemImage: nil,
                url: AirShareBrand.siteURL
            ),
            Credit(
                id: "delvek",
                title: "DELvEK",
                detail: "Trusted partner. Respected, protected apps updated daily with signed builds.",
                assetImage: "DelvekIcon",
                systemImage: nil,
                url: URL(string: "https://delvek.net")
            )
        ]
    }

    private var sponsors: [Sponsor] {
        [
            Sponsor(id: "mykall", name: "MYKALL", color: Color(red: 0.35, green: 0.95, blue: 0.45), url: nil),
            Sponsor(id: "jimedude", name: "JIMEDUDE.", color: Color(red: 0.45, green: 0.78, blue: 1.0), url: nil),
            Sponsor(id: "delvek", name: "DELvEK", color: Color(red: 0.72, green: 0.45, blue: 1.0), url: URL(string: "https://delvek.net"))
        ]
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 28) {
                hero
                creditsBlock
                sponsorsBlock
                footerJoke
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, tabBottomClearance)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("settings_about".localized)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hero: some View {
        VStack(spacing: 14) {
            Image(uiImage: AppIconView.loadIcon(AppIconManager.shared.currentAlternateIconName))
                .resizable()
                .scaledToFill()
                .frame(width: 112, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: Color.orange.opacity(0.35), radius: 22, y: 8)

            Text(AirShareBrand.displayName)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.primary)

            Text("settings_about_version_line".localized(
                arguments: [
                    "version": UpdateChecker.shared.currentVersion,
                    "ios": iosVersion
                ]
            ))
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private var creditsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("settings_about_credits".localized.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.8)

            VStack(spacing: 0) {
                ForEach(Array(credits.enumerated()), id: \.element.id) { index, credit in
                    creditRow(credit)
                    if index < credits.count - 1 {
                        Divider().padding(.leading, 54)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func creditRow(_ credit: Credit) -> some View {
        let row = HStack(spacing: 12) {
            Group {
                if let asset = credit.assetImage {
                    Image(asset)
                        .resizable()
                        .scaledToFill()
                } else if let system = credit.systemImage {
                    Image(systemName: system)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(accent.opacity(0.85))
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(credit.title)
                    .font(.system(size: 16, weight: .semibold))
                Text(credit.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if credit.url != nil {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())

        if let url = credit.url {
            Link(destination: url) { row }
                .buttonStyle(.plain)
        } else {
            row
        }
    }

    private var sponsorsBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("settings_about_sponsors".localized.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.8)

            HStack(spacing: 18) {
                ForEach(sponsors) { sponsor in
                    if let url = sponsor.url {
                        Link(destination: url) {
                            Text(sponsor.name)
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundStyle(sponsor.color)
                        }
                    } else {
                        Text(sponsor.name)
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(sponsor.color)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var footerJoke: some View {
        VStack(spacing: 14) {
            HStack {
                Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: 1)
                Image(systemName: "cylinder.split.1x2")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                Rectangle().fill(Color.secondary.opacity(0.35)).frame(height: 1)
            }

            Text("settings_about_footer_joke".localized)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)

            UnLCreditFooter(
                accent: themeManager.accentColor,
                titleColor: .secondary,
                titleSize: 11,
                subtitleSize: 9,
                compact: true
            )
        }
        .padding(.top, 8)
    }
}
