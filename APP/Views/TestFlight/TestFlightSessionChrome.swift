import SwiftUI

/// Shared account / region / catalog-count row used by the TestFlight catalog and Telegram sheet.
struct TestFlightSessionChrome: View {
    @ObservedObject var manager: TestFlightDownloadManager
    @EnvironmentObject private var themeManager: ThemeManager

    var filteredCount: Int? = nil
    /// When false, app counts live on the Telegram / My TestFlight Apps tabs instead.
    var showsAppCount: Bool = true
    var onAccounts: () -> Void
    var onRegions: () -> Void
    var trailing: AnyView? = nil

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onAccounts) {
                HStack(spacing: 4) {
                    Text(manager.accountEmail ?? "TestFlight")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            Button(action: onRegions) {
                HStack(spacing: 4) {
                    if manager.preferredRegion.isEmpty {
                        Image(systemName: "globe")
                            .font(.system(size: 10, weight: .semibold))
                        Text("testflight_region_auto".localized)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    } else {
                        Text(CountryHelpers.flag(country: manager.preferredRegion))
                            .font(.system(size: 11))
                        Text(RegionNames.localizedName(for: manager.preferredRegion))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(themeManager.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(themeManager.accentColor.opacity(0.12))
                )
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            // Active Apple ID storefront country (session), between region pill and refresh.
            if !manager.sessionCountryCode.isEmpty {
                HStack(spacing: 4) {
                    Text(CountryHelpers.flag(country: manager.sessionCountryCode))
                        .font(.system(size: 12))
                    Text(RegionNames.localizedName(for: manager.sessionCountryCode))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityLabel(
                    String(format: "testflight_account_storefront".localized, RegionNames.localizedName(for: manager.sessionCountryCode))
                )
            }

            if showsAppCount {
                if let filteredCount, filteredCount != manager.apps.count {
                    Text(String(format: "testflight_showing_filtered".localized, filteredCount, manager.apps.count))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    Text(String(format: "testflight_catalog_count".localized, manager.apps.count))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            if let trailing {
                trailing
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
