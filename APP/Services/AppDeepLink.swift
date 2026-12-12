import Foundation

@MainActor
enum AppDeepLink {
    static func handle(_ url: URL) {
        // a-Shell delvek-boot → on-device FairPlay folder handoff (iOS 27+).
        if FairPlayBootHandoff.handleDeepLink(url) { return }

        let scheme = url.scheme?.lowercased() ?? ""
        guard ["bambooapp", "airshare", "delvek"].contains(scheme), url.host == "tab" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let name = items.first(where: { $0.name == "name" })?.value,
              let tab = TabEnum(rawValue: name) else { return }
        TabRouter.shared.select(tab)
    }
}
