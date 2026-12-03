import Foundation
import SwiftUI
import UIKit
import ImageIO

/// Session-scoped GIF wallpaper behind app chrome (clears when the process exits unless persisted).
@MainActor
final class SessionGiphyBackground: ObservableObject {
    static let shared = SessionGiphyBackground()

    struct Clip: Identifiable, Equatable {
        let id: String
        let title: String
        let previewURL: URL
        let gifURL: URL
    }

    @Published var selectedURL: URL? {
        didSet {
            if let selectedURL {
                UserDefaults.standard.set(selectedURL.absoluteString, forKey: Keys.url)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.url)
            }
        }
    }
    @Published var opacity: Double = 0.28 {
        didSet { UserDefaults.standard.set(opacity, forKey: Keys.opacity) }
    }
    @Published var dim: Double = 0.55 {
        didSet { UserDefaults.standard.set(dim, forKey: Keys.dim) }
    }
    @Published var searchText = ""
    @Published private(set) var results: [Clip] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchError: String?

    /// Curated CDN clips — no API key required.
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

    private enum Keys {
        static let url = "SessionGiphy.url"
        static let opacity = "SessionGiphy.opacity"
        static let dim = "SessionGiphy.dim"
    }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Keys.url), let url = URL(string: raw) {
            selectedURL = url
        }
        if UserDefaults.standard.object(forKey: Keys.opacity) != nil {
            opacity = UserDefaults.standard.double(forKey: Keys.opacity)
        }
        if UserDefaults.standard.object(forKey: Keys.dim) != nil {
            dim = UserDefaults.standard.double(forKey: Keys.dim)
        }
    }

    var isActive: Bool { selectedURL != nil }

    func clear() {
        selectedURL = nil
        searchError = nil
    }

    func select(_ clip: Clip) {
        selectedURL = clip.gifURL
    }

    func applyPastedURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http" else {
            searchError = "chrome_giphy_bad_url".localized
            return
        }
        searchError = nil
        selectedURL = url
    }

    /// Giphy search when `GiphyAPIKey` is present in Info.plist; otherwise curated-only.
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
}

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

struct SessionGiphyBackgroundLayer: View {
    @ObservedObject private var store = SessionGiphyBackground.shared

    var body: some View {
        if let url = store.selectedURL {
            ZStack {
                AnimatedGIFView(url: url)
                    .opacity(store.opacity)
                Color.black.opacity(store.dim)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}
