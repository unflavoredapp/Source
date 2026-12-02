import SwiftUI
import UIKit

/// Observes running Live Activity snapshots for the edge process rim.
@MainActor
final class EdgeProcessController: ObservableObject {
    static let shared = EdgeProcessController()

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
        guard settings.shouldPresentEdgeIndicator else {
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

/// Screen-edge border while a process runs — wraps the display + notch like the mockup.
/// Touch the rim to reveal task details.
struct EdgeProcessBorderOverlay: View {
    @ObservedObject private var controller = EdgeProcessController.shared
    @ObservedObject private var islandSettings = IslandSettings.shared
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var revealed = false
    @State private var revealAnchor: UnitPoint = .trailing

    private var cutout: DeviceDisplayCutout { DeviceDisplayCutout.current }

    var body: some View {
        Group {
            if islandSettings.shouldPresentEdgeIndicator, let item = controller.activeItem {
                GeometryReader { geo in
                    let config = islandSettings.edgeConfig
                    let tint = borderTint(for: item, config: config)
                    let progress = min(max(item.progress, 0.02), 1)
                    let inset = max(0, config.cornerInset)
                    let line = max(1.5, config.borderWidth)

                    ZStack {
                        animatedEdge(
                            item: item,
                            config: config,
                            opacity: config.opacity,
                            line: line,
                            inset: inset,
                            progress: progress
                        )
                        .allowsHitTesting(false)

                        edgeHitZones(
                            size: geo.size,
                            slop: max(config.touchSlop, line + 10),
                            inset: inset
                        ) { point in
                            revealAnchor = anchor(for: point, in: geo.size)
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                revealed = true
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }

                        if revealed {
                            Color.black.opacity(0.28)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                                        revealed = false
                                    }
                                }

                            processCard(for: item, tint: tint)
                                .padding(.horizontal, 20)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: cardAlignment)
                                .padding(edgePadding(for: revealAnchor))
                                .transition(.scale(scale: 0.94, anchor: revealAnchor).combined(with: .opacity))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .ignoresSafeArea()
                .allowsHitTesting(true)
                .onChangeCompat(of: controller.activeItem?.id) { _ in
                    revealed = false
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: controller.activeItem?.id)
    }

    private var cardAlignment: Alignment {
        switch revealAnchor {
        case .leading: return .leading
        case .trailing: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        default: return .center
        }
    }

    private func edgePadding(for anchor: UnitPoint) -> EdgeInsets {
        switch anchor {
        case .leading: return EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 48)
        case .trailing: return EdgeInsets(top: 0, leading: 48, bottom: 0, trailing: 18)
        case .top: return EdgeInsets(top: ScreenSafeArea.top + 12, leading: 24, bottom: 0, trailing: 24)
        case .bottom: return EdgeInsets(top: 0, leading: 24, bottom: ScreenSafeArea.bottom + 88, trailing: 24)
        default: return EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 24)
        }
    }

    // MARK: - Border animations

    @ViewBuilder
    private func animatedEdge(
        item: TaskSnapshotItem,
        config: EdgeIndicatorConfig,
        opacity: CGFloat,
        line: CGFloat,
        inset: CGFloat,
        progress: CGFloat
    ) -> some View {
        let shape = DisplayEdgeBorderShape(cutout: cutout, inset: inset)
        let solid = borderTint(for: item, config: config)
        let needsClock = config.animationStyle.needsTimeline
            || config.colorMode == .rainbow

        if needsClock {
            TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                edgeFrame(
                    shape: shape,
                    item: item,
                    config: config,
                    solid: solid,
                    opacity: opacity,
                    line: line,
                    progress: progress,
                    time: t
                )
            }
        } else {
            edgeFrame(
                shape: shape,
                item: item,
                config: config,
                solid: solid,
                opacity: opacity,
                line: line,
                progress: progress,
                time: 0
            )
        }
    }

    @ViewBuilder
    private func edgeFrame(
        shape: DisplayEdgeBorderShape,
        item: TaskSnapshotItem,
        config: EdgeIndicatorConfig,
        solid: Color,
        opacity: CGFloat,
        line: CGFloat,
        progress: CGFloat,
        time: TimeInterval
    ) -> some View {
        let paint = strokePaint(for: item, config: config, opacity: opacity, time: time, solid: solid)
        let glow = glowColor(for: config, solid: solid, opacity: opacity)
        let speed = max(EdgeIndicatorConfig.minAnimationSpeed, config.animationSpeed)
        let phase = CGFloat(time * Double(speed)).truncatingRemainder(dividingBy: 1)

        switch config.animationStyle {
        case .glow:
            layeredStroke(shape: shape, paint: paint, glow: glow, line: line, from: 0, to: 1, track: false)

        case .pulse:
            let pulse = 0.55 + 0.45 * (0.5 + 0.5 * sin(time * Double(speed) * .pi * 2))
            layeredStroke(
                shape: shape,
                paint: paint,
                glow: glow,
                line: line * (0.85 + 0.35 * CGFloat(pulse)),
                from: 0,
                to: 1,
                track: false
            )
            .opacity(opacity * CGFloat(pulse))

        case .chase:
            chaseStroke(shape: shape, paint: paint, glow: glow, line: line, head: phase, length: 0.14, trackOpacity: 0.16)

        case .comet:
            chaseStroke(shape: shape, paint: paint, glow: glow, line: line, head: phase, length: 0.32, trackOpacity: 0.12)

        case .dash:
            ZStack {
                shape.stroke(glow.opacity(0.14), lineWidth: line)
                shape.stroke(
                    paint,
                    style: StrokeStyle(
                        lineWidth: line,
                        lineCap: .round,
                        lineJoin: .round,
                        dash: [7, 9],
                        dashPhase: -phase * 64
                    )
                )
                .shadow(color: glow.opacity(0.75), radius: 5)
            }

        case .sparkle:
            ZStack {
                shape.stroke(glow.opacity(0.12), lineWidth: max(1, line - 0.5))
                ForEach(0..<5, id: \.self) { index in
                    let offset = (phase + CGFloat(index) / 5).truncatingRemainder(dividingBy: 1)
                    shape
                        .trim(from: max(0, offset - 0.018), to: min(1, offset + 0.018))
                        .stroke(paint, style: StrokeStyle(lineWidth: line + 1.5, lineCap: .round))
                        .shadow(color: glow.opacity(0.9), radius: 4)
                }
            }

        case .progress:
            layeredStroke(
                shape: shape,
                paint: paint,
                glow: glow,
                line: line,
                from: 0,
                to: progress,
                track: true
            )
        }
    }

    private func chaseStroke(
        shape: DisplayEdgeBorderShape,
        paint: AngularGradient,
        glow: Color,
        line: CGFloat,
        head: CGFloat,
        length: CGFloat,
        trackOpacity: CGFloat
    ) -> some View {
        let wrappedHead = ((head % 1) + 1).truncatingRemainder(dividingBy: 1)
        let start = wrappedHead - length
        return ZStack {
            shape.stroke(glow.opacity(trackOpacity), lineWidth: line)
            if start >= 0 {
                shape
                    .trim(from: start, to: wrappedHead)
                    .stroke(paint, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                    .shadow(color: glow.opacity(0.9), radius: 6)
            } else {
                shape
                    .trim(from: 0, to: wrappedHead)
                    .stroke(paint, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                shape
                    .trim(from: 1 + start, to: 1)
                    .stroke(paint, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                    .shadow(color: glow.opacity(0.9), radius: 6)
            }
        }
    }

    private func layeredStroke(
        shape: DisplayEdgeBorderShape,
        paint: AngularGradient,
        glow: Color,
        line: CGFloat,
        from: CGFloat,
        to: CGFloat,
        track: Bool
    ) -> some View {
        ZStack {
            shape
                .trim(from: from, to: to)
                .stroke(glow.opacity(0.35), lineWidth: line + 10)
                .blur(radius: 8)
            shape
                .trim(from: from, to: to)
                .stroke(glow.opacity(0.55), lineWidth: line + 4)
                .blur(radius: 3)
            if track {
                shape.stroke(glow.opacity(0.18), lineWidth: line)
            }
            shape
                .trim(from: from, to: to)
                .stroke(paint, style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
                .shadow(color: glow.opacity(0.85), radius: 5)
        }
    }

    private func strokePaint(
        for item: TaskSnapshotItem,
        config: EdgeIndicatorConfig,
        opacity: CGFloat,
        time: TimeInterval,
        solid: Color
    ) -> AngularGradient {
        switch config.colorMode {
        case .rainbow:
            let speed = max(EdgeIndicatorConfig.minRainbowSpeed, config.rainbowSpeed)
            let phase = time * Double(speed)
            let angle = Angle.degrees(phase.truncatingRemainder(dividingBy: 1) * 360)
            return AngularGradient(
                colors: EdgeIndicatorConfig.rainbowColors.map { $0.opacity(opacity) },
                center: .center,
                angle: angle
            )
        case .mismatch:
            return AngularGradient(
                colors: [
                    config.tintColor.opacity(opacity),
                    config.secondColor.opacity(opacity),
                    config.tintColor.opacity(opacity * 0.85),
                    config.secondColor.opacity(opacity),
                    config.tintColor.opacity(opacity)
                ],
                center: .center
            )
        case .accent, .solid:
            let c = solid.opacity(opacity)
            return AngularGradient(colors: [c, c], center: .center)
        }
    }

    private func glowColor(for config: EdgeIndicatorConfig, solid: Color, opacity: CGFloat) -> Color {
        switch config.colorMode {
        case .rainbow: return EdgeIndicatorConfig.rainbowColors[4].opacity(opacity)
        case .mismatch: return config.tintColor.opacity(opacity)
        case .accent, .solid: return solid.opacity(opacity)
        }
    }

    // MARK: - Hit zones

    private func edgeHitZones(
        size: CGSize,
        slop: CGFloat,
        inset: CGFloat,
        onHit: @escaping (CGPoint) -> Void
    ) -> some View {
        let outer = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
        return ZStack {
            Color.clear
                .frame(width: outer.width, height: slop)
                .contentShape(Rectangle())
                .position(x: outer.midX, y: outer.minY + slop / 2)
                .onTapGesture { onHit(CGPoint(x: outer.midX, y: outer.minY)) }
            Color.clear
                .frame(width: outer.width, height: slop)
                .contentShape(Rectangle())
                .position(x: outer.midX, y: outer.maxY - slop / 2)
                .onTapGesture { onHit(CGPoint(x: outer.midX, y: outer.maxY)) }
            Color.clear
                .frame(width: slop, height: max(0, outer.height - slop * 2))
                .contentShape(Rectangle())
                .position(x: outer.minX + slop / 2, y: outer.midY)
                .onTapGesture { onHit(CGPoint(x: outer.minX, y: outer.midY)) }
            Color.clear
                .frame(width: slop, height: max(0, outer.height - slop * 2))
                .contentShape(Rectangle())
                .position(x: outer.maxX - slop / 2, y: outer.midY)
                .onTapGesture { onHit(CGPoint(x: outer.maxX, y: outer.midY)) }
        }
        .frame(width: size.width, height: size.height)
    }

    private func anchor(for point: CGPoint, in size: CGSize) -> UnitPoint {
        let left = point.x / max(size.width, 1)
        let top = point.y / max(size.height, 1)
        if left < 0.2 { return .leading }
        if left > 0.8 { return .trailing }
        if top < 0.25 { return .top }
        if top > 0.75 { return .bottom }
        return point.x < size.width / 2 ? .leading : .trailing
    }

    // MARK: - Reveal card

    private func processCard(for item: TaskSnapshotItem, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol(for: item.kind))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(tint.opacity(0.16)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? label(for: item.kind) : item.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.phase.isEmpty ? label(for: item.kind) : item.phase)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(progressLabel(item.progress))
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
            }

            ProgressView(value: min(max(item.progress, 0), 1))
                .progressViewStyle(.linear)
                .tint(tint)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                revealed = false
                open(item)
            } label: {
                Text("live_island_open_task".localized)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: 320)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    // MARK: - Helpers

    private func borderTint(for item: TaskSnapshotItem, config: EdgeIndicatorConfig) -> Color {
        switch item.status {
        case "done": return .green
        case "failed": return .red
        case "cancelled": return .gray
        case "paused": return .orange
        default:
            switch config.colorMode {
            case .accent: return themeManager.accentColor
            case .solid, .mismatch, .rainbow: return config.tintColor
            }
        }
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

typealias NotchIslandController = EdgeProcessController
typealias NotchIslandOverlay = EdgeProcessBorderOverlay
