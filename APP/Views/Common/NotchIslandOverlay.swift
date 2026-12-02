import SwiftUI
import UIKit

/// Observes running Live Activity snapshots for the soft notch island.
@MainActor
final class NotchIslandController: ObservableObject {
    static let shared = NotchIslandController()

    @Published private(set) var activeItem: TaskSnapshotItem?

    private var observers: [NSObjectProtocol] = []
    private var pollTimer: Timer?

    private init() {
        refresh()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .islandSnapshotsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        observers.append(center.addObserver(
            forName: .islandSettingsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
        startPolling()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        pollTimer?.invalidate()
    }

    func refresh() {
        let settings = IslandSettings.shared
        guard settings.shouldPresentSoftIsland else {
            activeItem = nil
            return
        }
        let items = TaskSnapshotStore.load()
            .filter { $0.isRunning && settings.isVisible($0.kind) && $0.kind != IslandTaskKind.app }
            .sorted { $0.updatedAt > $1.updatedAt }
        activeItem = items.first
    }

    private func startPolling() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }
}

/// Soft Dynamic Island pill for notch screens (iPhone 13 family).
struct NotchIslandOverlay: View {
    @ObservedObject private var controller = NotchIslandController.shared
    @ObservedObject private var islandSettings = IslandSettings.shared
    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        Group {
            if islandSettings.shouldPresentSoftIsland, let item = controller.activeItem {
                GeometryReader { geo in
                    let config = islandSettings.notchConfig
                    let width = min(
                        geo.size.width - config.horizontalPadding * 2,
                        geo.size.width * config.widthScale
                    )
                    VStack(spacing: 0) {
                        pill(for: item, width: max(120, width), config: config)
                            .padding(.top, ScreenSafeArea.top * 0.35 + max(0, config.topOffset))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(true)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: controller.activeItem?.id)
    }

    private func pill(for item: TaskSnapshotItem, width: CGFloat, config: NotchIslandConfig) -> some View {
        let appearance = config.appearance
        let accent = tint(for: item)
        let corner = min(config.cornerRadius, config.height / 2)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            open(item)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol(for: item.kind))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title.isEmpty ? label(for: item.kind) : item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !item.phase.isEmpty {
                        Text(item.phase)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Text(progressLabel(item.progress))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
            }
            .padding(.horizontal, 14)
            .frame(width: width, height: config.height, alignment: .center)
            .background {
                ZStack {
                    if appearance.useMaterial {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .fill(.ultraThinMaterial)
                    }
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(appearance.fillColor)
                    if appearance.tintOpacity > 0.01 {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .fill(appearance.tintColor)
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Color.white.opacity(appearance.borderOpacity), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .shadow(
                color: Color.black.opacity(appearance.shadowOpacity),
                radius: appearance.shadowRadius,
                y: 4
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
    }

    private func progressLabel(_ progress: Double) -> String {
        let clamped = min(max(progress, 0), 1)
        if clamped <= 0 { return "…" }
        return "\(Int(clamped * 100))%"
    }

    private func symbol(for kind: String) -> String {
        switch kind {
        case IslandTaskKind.download: return "arrow.down.to.line"
        case IslandTaskKind.sign: return "signature"
        case IslandTaskKind.decrypt: return "lock.open"
        case IslandTaskKind.install: return "shippingbox"
        default: return "circle.dotted"
        }
    }

    private func label(for kind: String) -> String {
        switch kind {
        case IslandTaskKind.download: return "live_island_download".localized
        case IslandTaskKind.sign: return "live_island_sign".localized
        case IslandTaskKind.decrypt: return "live_island_decrypt".localized
        case IslandTaskKind.install: return "live_island_install".localized
        default: return "live_island".localized
        }
    }

    private func tint(for item: TaskSnapshotItem) -> Color {
        switch item.status {
        case "done": return .green
        case "failed": return .red
        case "cancelled": return .gray
        case "paused": return .orange
        default:
            return item.kind == IslandTaskKind.sign ? .purple : themeManager.accentColor
        }
    }

    private func open(_ item: TaskSnapshotItem) {
        switch item.kind {
        case IslandTaskKind.decrypt:
            TabRouter.shared.requested = .decrypt
        case IslandTaskKind.sign:
            TabRouter.shared.requested = .sign
        case IslandTaskKind.download, IslandTaskKind.install:
            TabRouter.shared.requested = .downloads
        default:
            break
        }
    }
}
