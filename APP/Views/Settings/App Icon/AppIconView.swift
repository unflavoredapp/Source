import SwiftUI
import UIKit

struct AltIcon: Identifiable {
	var displayName: String
	var author: String
	var key: String?
	var image: UIImage
	var id: String { key ?? displayName }

	init(displayName: String, author: String, key: String? = nil) {
		self.displayName = displayName
		self.author = author
		self.key = key
		self.image = AppIconView.loadIcon(key)
	}
}

extension Image {
    func appIconStyle() -> some View {
        self
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            .padding(8)
    }
}

extension AppIconView {

	/// Default + the six neon AirShare marks only.
	private static let iconCatalog: [(key: String?, displayNameKey: String, authorKey: String)] = [
		(nil, "icon_default", "icon_author"),
		("airshare_neon_blue", "icon_neon_blue", "icon_hex_blue"),
		("airshare_neon_purple", "icon_neon_purple", "icon_hex_purple"),
		("airshare_neon_pink", "icon_neon_pink", "icon_hex_pink"),
		("airshare_neon_green", "icon_neon_green", "icon_hex_green"),
		("airshare_neon_yellow", "icon_neon_yellow", "icon_hex_yellow"),
		("airshare_neon_red", "icon_neon_red", "icon_hex_red"),
	]

	static var knownAlternateKeys: Set<String> {
		Set(iconCatalog.compactMap(\.key))
	}

	static func loadIcon(_ name: String?) -> UIImage {
		guard let iconName = name else {
			if let logo = UIImage(named: "AppLogo") {
				return logo
			}
			return UIImage(systemName: "app.fill") ?? UIImage()
		}

		if iconName == "app" {
			if let logo = UIImage(named: "AppLogo") {
				return logo
			}
		}

		if let image = UIImage(named: iconName) {
			return image
		}

		return UIImage(systemName: "app.fill") ?? UIImage()
	}

	static func displayName(for key: String?) -> String {
		if let match = iconCatalog.first(where: { $0.key == key }) {
			return match.displayNameKey.localized
		}
		if let key, !key.isEmpty { return key }
		return "icon_default".localized
	}

	static func getAllIconsFromFolder() -> [AltIcon] {
		iconCatalog.map { info in
			AltIcon(
				displayName: info.displayNameKey.localized,
				author: info.authorKey.localized,
				key: info.key
			)
		}
	}
}

struct AppIconView: View {
	@Binding var currentIcon: String?
	@State private var showingSuccess = false
	@EnvironmentObject private var themeManager: ThemeManager

	var allIcons: [AltIcon] {
		AppIconView.getAllIconsFromFolder()
	}

	var body: some View {
		ScrollView {
			VStack(spacing: 22) {
				presentIconCard

				Text("settings_app_icon_choose".localized)
					.font(.system(size: 12, weight: .bold))
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity, alignment: .leading)
					.padding(.horizontal, 16)

				LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
					ForEach(allIcons) { icon in
						_icon(icon: icon)
					}
				}
				.padding(.horizontal, 16)
			}
			.padding(.bottom, 30)
		}
		.background {
			ContentCanvasBackground()
				.environmentObject(themeManager)
		}
		.navigationTitle("app_icon".localized)
		.onAppear {
			var selected = AppIconManager.shared.currentAlternateIconName
			// Retired Unlicense / kana icons — fall back to default.
			if let name = selected, !Self.knownAlternateKeys.contains(name) {
				AppIconManager.shared.setAlternateIconName(nil) { _, _ in }
				selected = nil
			}
			currentIcon = selected
		}
	}

	/// Live Home Screen icon — shown separately from the picker grid.
	private var presentIconCard: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("settings_app_icon_present".localized.uppercased())
				.font(.system(size: 12, weight: .semibold))
				.foregroundStyle(.secondary)
				.tracking(0.6)

			HStack(spacing: 16) {
				Image(uiImage: AppIconView.loadIcon(currentIcon))
					.resizable()
					.scaledToFill()
					.frame(width: 88, height: 88)
					.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
					.overlay(
						RoundedRectangle(cornerRadius: 20, style: .continuous)
							.strokeBorder(themeManager.accentColor.opacity(0.55), lineWidth: 2)
					)

				VStack(alignment: .leading, spacing: 6) {
					Text(AppIconView.displayName(for: currentIcon))
						.font(.system(size: 18, weight: .semibold))
					Text("settings_app_icon_present_hint".localized)
						.font(.system(size: 13))
						.foregroundStyle(.secondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
			}
		}
		.padding(.horizontal, 16)
		.padding(.top, 8)
	}
}

extension AppIconView {
	@ViewBuilder
	private func _icon(
		icon: AltIcon
	) -> some View {
		let isSelected: Bool = {
			if icon.key == "app" {
				return currentIcon == nil
			} else {
				return currentIcon == icon.key
			}
		}()

		Button {
			if isSelected { return }

			let iconNameToSet = icon.key == "app" ? nil : icon.key

			AppIconManager.shared.setAlternateIconName(iconNameToSet) { success, error in
				DispatchQueue.main.async {
					if success {
						currentIcon = iconNameToSet
					showingSuccess = true
					let impactFeedback = UINotificationFeedbackGenerator()
					impactFeedback.notificationOccurred(.success)
				} else {
					let impactFeedback = UINotificationFeedbackGenerator()
					impactFeedback.notificationOccurred(.error)
				}
				}
			}
		} label: {
			VStack(alignment: .center, spacing: 8) {
				ZStack {
					if icon.image.size.width > 0 && icon.image.size.height > 0 {
						Image(uiImage: icon.image)
							.appIconStyle()
					} else {
						RoundedRectangle(cornerRadius: 13)
							.fill(Color(.systemGray5))
							.frame(width: 64, height: 64)
							.overlay(
								Image(systemName: "app.fill")
									.font(.system(size: 30))
									.foregroundColor(.secondary)
							)
							.padding(8)
					}

					if isSelected {
						VStack {
							Spacer()
							HStack {
								Spacer()
								Image(systemName: "checkmark.circle.fill")
									.font(.system(size: 24, weight: .bold))
									.foregroundColor(.accentColor)
									.background(Color.white.clipShape(Circle()))
									.padding(.trailing, 2)
									.padding(.bottom, 2)
							}
						}
					}
				}

				Text(icon.displayName)
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)
				if icon.key != nil {
					Text(icon.author)
						.font(.system(size: 11, weight: .medium, design: .monospaced))
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
			}
		}
		.buttonStyle(.plain)
	}
}
