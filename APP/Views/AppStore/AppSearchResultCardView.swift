import SwiftUI
import UIKit

/// Decrypt / App Store search row — Browse-style layout (title + 2-line scroll
/// description; size above download, version below).
struct AppSearchResultCardView: View {
    let app: iTunesSearchResult
    let onTap: () -> Void
    var onGetAction: (() -> Void)? = nil
    var isDownloading: Bool
    var isPreview: Bool = false
    var showLicenseHint: Bool = false
    var isOwned: Bool? = nil
    var onHistory: (() -> Void)? = nil
    var actionTitle: String? = nil
    var iconURLOverride: String? = nil

    @EnvironmentObject var themeManager: ThemeManager

    private var accent: Color { themeManager.accentColor }

    private var descriptionLine: String {
        let raw = (app.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        let oneLine = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return oneLine.hasPrefix("•") ? oneLine : "• \(oneLine)"
    }

    var body: some View {
        VStack(alignment: .center, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                appIconView
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !descriptionLine.isEmpty {
                        ScrollView(.vertical, showsIndicators: false) {
                            Text(descriptionLine)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 36)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)

                VStack(alignment: .trailing, spacing: 6) {
                    if !app.formattedFileSize.isEmpty {
                        Text(app.formattedFileSize)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    trailingAction

                    if !app.version.isEmpty {
                        Text(app.version)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            if !isPreview {
                screenshotsSection
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .id(app.trackId)
    }

    private var appIconView: some View {
        Group {
            if let iconURL = iconURLOverride ?? app.artworkUrl100 ?? app.artworkUrl512,
               let url = URL(string: iconURL), url.isFileURL,
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
            } else if let iconURL = iconURLOverride ?? app.artworkUrl100 ?? app.artworkUrl512,
                      let url = URL(string: iconURL) {
                ResourceImage(
                    url: url,
                    pointSize: CGSize(width: 56, height: 56),
                    contentMode: .fill,
                    cornerRadius: 12,
                    showsBorder: true,
                    placeholderColor: FlatChrome.row
                )
                .frame(width: 56, height: 56)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(FlatChrome.row)
                    .overlay(
                        Image(systemName: "app.fill")
                            .foregroundStyle(.secondary)
                    )
                    .frame(width: 56, height: 56)
            }
        }
    }

    @ViewBuilder
    private var trailingAction: some View {
        if isDownloading {
            ZStack {
                Circle().stroke(accent.opacity(0.25), lineWidth: 3)
                ProgressView().tint(accent).scaleEffect(0.7)
            }
            .frame(width: 30, height: 30)
        } else {
            Button {
                (onGetAction ?? onTap)()
            } label: {
                Image(systemName: isOwned == true ? "checkmark.circle.fill" : "arrow.down")
                    .font(.system(size: isOwned == true ? 22 : 20, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(actionTitle ?? (isOwned == true ? "status_owned".localized : "get".localized))
        }
    }

    @ViewBuilder
    private var screenshotsSection: some View {
        let screenshots = app.screenshotUrls ?? app.ipadScreenshotUrls ?? []
        if !screenshots.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(screenshots.prefix(8).enumerated()), id: \.offset) { _, screenshotURL in
                        if let url = URL(string: screenshotURL) {
                            AsyncImage(url: url) { phase in
                                if let img = phase.image {
                                    img.resizable().scaledToFill()
                                } else {
                                    FlatChrome.row.overlay(ProgressView().tint(accent))
                                }
                            }
                            .frame(width: 126, height: 270)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(FlatChrome.hairline, lineWidth: 1)
                            )
                            .onTapGesture(perform: onTap)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

extension iTunesSearchResult {
    var formattedFileSize: String {
        guard let raw = fileSizeBytes, let bytes = Int64(raw), bytes > 0 else { return "" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    var relativeReleaseLabel: String {
        let raw = currentVersionReleaseDate ?? releaseDate
        guard let raw, let date = Self.parseAppleDate(raw) else { return "" }
        let days = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "1 day ago" }
        if days < 30 { return "\(days) days ago" }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: date)
    }

    private static func parseAppleDate(_ s: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return f.date(from: s)
    }
}
