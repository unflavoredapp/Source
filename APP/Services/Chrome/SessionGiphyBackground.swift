import Foundation
import SwiftUI
import UIKit
import ImageIO

/// Per-chrome GIF media for floating top / bottom bars, account dropdown, and theme panel.
@MainActor
final class ChromeBarGiphyStore: ObservableObject {
    static let shared = ChromeBarGiphyStore()

    enum Slot: String, CaseIterable, Identifiable {
        case top
        case bottom
        case account
        case theme
        var id: String { rawValue }
    }

    struct Clip: Identifiable, Equatable {
        let id: String
        let title: String
        let previewURL: URL
        let gifURL: URL
    }

    struct Media: Equatable {
        var url: URL?
        /// 1…3 — how zoomed the GIF is inside the bar.
        var zoom: Double = 1.35
        /// -0.5…0.5 normalized pan inside the bar.
        var offsetX: Double = 0
        var offsetY: Double = 0
        /// GIF layer opacity over glass/fill.
        var opacity: Double = 0.92

        var isActive: Bool { url != nil }
    }

    @Published var top = Media() {
        didSet { persist(.top, top) }
    }
    @Published var bottom = Media() {
        didSet { persist(.bottom, bottom) }
    }
    @Published var account = Media() {
        didSet { persist(.account, account) }
    }
    @Published var theme = Media() {
        didSet { persist(.theme, theme) }
    }

    @Published var searchText = ""
    @Published private(set) var results: [Clip] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchError: String?

    let curated: [Clip] = [
        Clip(
            id: "aurora",
            title: "Aurora",
            previewURL: URL(string: "https://media.giphy.com/media/3o7abKhOpu0NwenH3O/200w.gif")!,
            gifURL: URL(string: "https://media.giphy.com/media/3o7abKhOpu0NwenH3O/giphy.gif")!
        ),
        Clip(
            id: "neon",
            title: "Neon",
            previewURL: URL(string: "https://media.giphy.com/media/l0MYC0LjbYqzs0ZfO/200w.gif")!,
            gifURL: URL(string: "https://media.giphy.com/media/l0MYC0LjbYqzs0ZfO/giphy.gif")!
        ),
        Clip(
            id: "waves",
            title: "Waves",
            previewURL: URL(string: "https://media.giphy.com/media/xT9IgG50Fb7Y0hNuFi/200w.gif")!,
            gifURL: URL(string: "https://media.giphy.com/media/xT9IgG50Fb7Y0hNuFi/giphy.gif")!
        ),
        Clip(
            id: "grid",
            title: "Grid",
            previewURL: URL(string: "https://media.giphy.com/media/26tn33aiBpfFJTQDy/200w.gif")!,
            gifURL: URL(string: "https://media.giphy.com/media/26tn33aiBpfFJTQDy/giphy.gif")!
        ),
        Clip(
            id: "soft",
            title: "Soft",
            previewURL: URL(string: "https://media.giphy.com/media/l0HlNQ03J5JxX6lva/200w.gif")!,
            gifURL: URL(string: "https://media.giphy.com/media/l0HlNQ03J5JxX6lva/giphy.gif")!
        )
    ]

    private init() {
        top = load(.top)
        bottom = load(.bottom)
        account = load(.account)
        theme = load(.theme)
        // Migrate legacy full-screen session GIF onto the bottom bar once.
        if bottom.url == nil,
           let legacy = UserDefaults.standard.string(forKey: "SessionGiphy.url"),
           let url = URL(string: legacy) {
            var media = bottom
            media.url = url
            if UserDefaults.standard.object(forKey: "SessionGiphy.opacity") != nil {
                media.opacity = max(0.35, UserDefaults.standard.double(forKey: "SessionGiphy.opacity"))
            }
            bottom = media
            UserDefaults.standard.removeObject(forKey: "SessionGiphy.url")
        }
    }

    func media(for slot: Slot) -> Media {
        switch slot {
        case .top: return top
        case .bottom: return bottom
        case .account: return account
        case .theme: return theme
        }
    }

    func setMedia(_ media: Media, for slot: Slot) {
        switch slot {
        case .top: top = media
        case .bottom: bottom = media
        case .account: account = media
        case .theme: theme = media
        }
    }

    func clear(_ slot: Slot) {
        var media = media(for: slot)
        media.url = nil
        setMedia(media, for: slot)
        searchError = nil
    }

    func select(_ clip: Clip, for slot: Slot) {
        var media = media(for: slot)
        media.url = clip.gifURL
        setMedia(media, for: slot)
    }

    func applyPastedURL(_ raw: String, for slot: Slot) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" else {
            searchError = "chrome_giphy_bad_url".localized
            return
        }
        searchError = nil
        var media = media(for: slot)
        media.url = url
        setMedia(media, for: slot)
    }

    func search() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            results = []
            return
        }
        guard let key = Bundle.main.object(forInfoDictionaryKey: "GiphyAPIKey") as? String,
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            searchError = "chrome_giphy_need_key".localized
            results = []
            return
        }

        isSearching = true
        searchError = nil
        defer { isSearching = false }

        var components = URLComponents(string: "https://api.giphy.com/v1/gifs/search")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "24"),
            URLQueryItem(name: "rating", value: "pg-13"),
            URLQueryItem(name: "lang", value: "en")
        ]
        guard let url = components.url else { return }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                searchError = "chrome_giphy_search_failed".localized
                return
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let list = json["data"] as? [[String: Any]] else {
                searchError = "chrome_giphy_search_failed".localized
                return
            }
            results = list.compactMap { item in
                guard let id = item["id"] as? String,
                      let images = item["images"] as? [String: Any],
                      let preview = (images["fixed_width"] as? [String: Any])?["url"] as? String
                        ?? (images["preview_gif"] as? [String: Any])?["url"] as? String,
                      let full = (images["original"] as? [String: Any])?["url"] as? String
                        ?? (images["downsized"] as? [String: Any])?["url"] as? String,
                      let previewURL = URL(string: preview),
                      let gifURL = URL(string: full) else { return nil }
                let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return Clip(
                    id: id,
                    title: (title?.isEmpty == false) ? title! : id,
                    previewURL: previewURL,
                    gifURL: gifURL
                )
            }
        } catch {
            searchError = error.localizedDescription
        }
    }

    private func keyPrefix(_ slot: Slot) -> String { "ChromeBarGiphy.\(slot.rawValue)" }

    private func persist(_ slot: Slot, _ media: Media) {
        let prefix = keyPrefix(slot)
        if let url = media.url {
            UserDefaults.standard.set(url.absoluteString, forKey: "\(prefix).url")
        } else {
            UserDefaults.standard.removeObject(forKey: "\(prefix).url")
        }
        UserDefaults.standard.set(media.zoom, forKey: "\(prefix).zoom")
        UserDefaults.standard.set(media.offsetX, forKey: "\(prefix).offsetX")
        UserDefaults.standard.set(media.offsetY, forKey: "\(prefix).offsetY")
        UserDefaults.standard.set(media.opacity, forKey: "\(prefix).opacity")
    }

    private func load(_ slot: Slot) -> Media {
        let prefix = keyPrefix(slot)
        var media = Media()
        if let raw = UserDefaults.standard.string(forKey: "\(prefix).url"), let url = URL(string: raw) {
            media.url = url
        }
        if UserDefaults.standard.object(forKey: "\(prefix).zoom") != nil {
            media.zoom = UserDefaults.standard.double(forKey: "\(prefix).zoom")
        }
        if UserDefaults.standard.object(forKey: "\(prefix).offsetX") != nil {
            media.offsetX = UserDefaults.standard.double(forKey: "\(prefix).offsetX")
        }
        if UserDefaults.standard.object(forKey: "\(prefix).offsetY") != nil {
            media.offsetY = UserDefaults.standard.double(forKey: "\(prefix).offsetY")
        }
        if UserDefaults.standard.object(forKey: "\(prefix).opacity") != nil {
            media.opacity = UserDefaults.standard.double(forKey: "\(prefix).opacity")
        }
        return media
    }
}

/// Back-compat alias used by older call sites.
typealias SessionGiphyBackground = ChromeBarGiphyStore

// MARK: - Animated GIF view

struct AnimatedGIFView: UIViewRepresentable {
    let url: URL
    var contentMode: UIView.ContentMode = .scaleAspectFill

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = contentMode
        view.clipsToBounds = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        uiView.contentMode = contentMode
        let token = url.absoluteString
        guard context.coordinator.loadedToken != token else { return }
        context.coordinator.loadedToken = token
        context.coordinator.task?.cancel()
        context.coordinator.task = Task {
            let image = await Self.loadAnimatedImage(from: url)
            await MainActor.run {
                guard context.coordinator.loadedToken == token else { return }
                uiView.image = image
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var loadedToken: String?
        var task: Task<Void, Never>?
    }

    private static func loadAnimatedImage(from url: URL) async -> UIImage? {
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            return animatedImage(from: data) ?? UIImage(data: data)
        } catch {
            return nil
        }
    }

    private static func animatedImage(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else {
            guard let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return UIImage(cgImage: cg)
        }
        var frames: [UIImage] = []
        var duration: Double = 0
        for index in 0..<count {
            guard let cg = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: cg))
            duration += frameDuration(source: source, index: index)
        }
        guard !frames.isEmpty else { return nil }
        if duration < 0.05 { duration = Double(frames.count) * 0.1 }
        return UIImage.animatedImage(with: frames, duration: duration)
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] else {
            return 0.1
        }
        if let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.011 {
            return unclamped
        }
        if let delay = gif[kCGImagePropertyGIFDelayTime] as? Double, delay > 0.011 {
            return delay
        }
        return 0.1
    }
}

/// GIF clipped inside a chrome bar with zoom + pan.
struct ChromeBarGIFFill: View {
    let media: ChromeBarGiphyStore.Media

    var body: some View {
        if let url = media.url {
            GeometryReader { geo in
                AnimatedGIFView(url: url)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(max(1, media.zoom))
                    .offset(
                        x: media.offsetX * geo.size.width,
                        y: media.offsetY * geo.size.height
                    )
                    .opacity(media.opacity)
                    .clipped()
            }
            .allowsHitTesting(false)
        }
    }
}

/// Deprecated full-screen session wallpaper — kept empty so old call sites compile.
struct SessionGiphyBackgroundLayer: View {
    var body: some View { EmptyView() }
}

// MARK: - Settings section (top / bottom)

/// Curated pickers + zoom / pan / opacity for one chrome bar GIF.
struct ChromeBarGIFSettingsSection: View {
    let slot: ChromeBarGiphyStore.Slot
    @ObservedObject private var store = ChromeBarGiphyStore.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var pasteURL = ""

    private var media: ChromeBarGiphyStore.Media { store.media(for: slot) }

    private var mediaBinding: Binding<ChromeBarGiphyStore.Media> {
        Binding(
            get: { store.media(for: slot) },
            set: { store.setMedia($0, for: slot) }
        )
    }

    var body: some View {
        Section {
            if media.isActive {
                HStack {
                    Text("chrome_giphy_active".localized)
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button("chrome_giphy_clear".localized) {
                        store.clear(slot)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(themeManager.accentColor)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.curated) { clip in
                        Button {
                            store.select(clip, for: slot)
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                AnimatedGIFView(url: clip.previewURL)
                                    .frame(width: 96, height: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.65)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Text(clip.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(8)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        media.url == clip.gifURL
                                            ? themeManager.accentColor
                                            : Color.white.opacity(0.12),
                                        lineWidth: media.url == clip.gifURL ? 2 : 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))

            HStack(spacing: 8) {
                TextField("chrome_giphy_paste".localized, text: $pasteURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 13))
                Button("chrome_giphy_apply".localized) {
                    store.applyPastedURL(pasteURL, for: slot)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(themeManager.accentColor)
                .disabled(pasteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 8) {
                TextField("chrome_giphy_search".localized, text: $store.searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 13))
                    .onSubmit { Task { await store.search() } }
                Button {
                    Task { await store.search() }
                } label: {
                    if store.isSearching {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "magnifyingglass")
                    }
                }
                .foregroundStyle(themeManager.accentColor)
            }

            if let err = store.searchError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !store.results.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.results) { clip in
                            Button {
                                store.select(clip, for: slot)
                            } label: {
                                AnimatedGIFView(url: clip.previewURL)
                                    .frame(width: 72, height: 54)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(
                                                media.url == clip.gifURL
                                                    ? themeManager.accentColor
                                                    : Color.clear,
                                                lineWidth: 2
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if media.isActive {
                zoomSlider
                panSlider(
                    title: "chrome_giphy_pan_x".localized,
                    value: Binding(
                        get: { mediaBinding.wrappedValue.offsetX },
                        set: { mediaBinding.wrappedValue.offsetX = $0 }
                    )
                )
                panSlider(
                    title: "chrome_giphy_pan_y".localized,
                    value: Binding(
                        get: { mediaBinding.wrappedValue.offsetY },
                        set: { mediaBinding.wrappedValue.offsetY = $0 }
                    )
                )
                percentSlider(
                    title: "chrome_giphy_opacity".localized,
                    value: Binding(
                        get: { mediaBinding.wrappedValue.opacity },
                        set: { mediaBinding.wrappedValue.opacity = $0 }
                    )
                )
            }
        } header: {
            Text("chrome_giphy_section".localized)
        } footer: {
            Text("chrome_giphy_footer".localized)
                .font(.caption)
        }
    }

    private var zoomSlider: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("chrome_giphy_zoom".localized).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f%%", media.zoom * 100))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(
                value: Binding(
                    get: { mediaBinding.wrappedValue.zoom },
                    set: { mediaBinding.wrappedValue.zoom = $0 }
                ),
                in: 1...3,
                step: 0.05
            )
            .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    private func panSlider(title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%+.0f%%", value.wrappedValue * 100))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: -0.5...0.5, step: 0.01)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }

    private func percentSlider(title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Text(String(format: "%.0f%%", value.wrappedValue * 100))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundColor(themeManager.accentColor)
            }
            Slider(value: value, in: 0.15...1, step: 0.01)
                .tint(themeManager.accentColor)
        }
        .padding(.vertical, 4)
    }
}
