import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// Connection Controller — AirShare NativeInstallScreen port for AirShare.
struct InstallMethodSettingsView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @Environment(\.dismiss) private var dismiss

    @State private var method = InstallMethod.current
    @ObservedObject private var manager = DeviceInstallationManager.shared
    @ObservedObject private var pairing = DevicePairingService.shared
    @ObservedObject private var installer = NativeInstaller.shared
    @ObservedObject private var reconnect = VPNReconnectCoordinator.shared
    @AppStorage(VPNReconnectCoordinator.enabledKey) private var reconnectOn = false
    @AppStorage(VPNReconnectCoordinator.shortcutNameKey) private var shortcutName = VPNReconnectCoordinator.defaultShortcutName
    @AppStorage(VPNReconnectCoordinator.presentationKey) private var presentation = VPNReconnectPresentation.shareSheet.rawValue
    @ObservedObject private var appUpdater = AppAutoUpdater.shared
    @AppStorage(AppAutoUpdater.enabledKey) private var autoApps = false
    @AppStorage(AppAutoUpdater.wifiOnlyKey) private var wifiOnly = false
    @AppStorage(AppAutoUpdater.chargingOnlyKey) private var chargingOnly = false
    @AppStorage(AppAutoUpdater.certRefreshKey) private var certRefresh = false
    @AppStorage("APP.uploadChunkMB") private var chunkMB = 4
    @AppStorage(BackgroundKeepAlive.enabledKey) private var keepAlive = true
    @AppStorage(BackgroundKeepAlive.locationKeepAliveKey) private var locationKeepAlive = false
    @AppStorage("APP.autoInstallAfterSign") private var autoInstallAfterSign = false
    @AppStorage("APP.cellularNativeInstall") private var cellularNativeInstall = true
    @AppStorage(BackgroundKeepAlive.songTitleKey) private var songTitle = ""
    @ObservedObject private var keepAliveEngine = BackgroundKeepAlive.shared
    @ObservedObject private var appStoreCtl = AppStoreCtl.shared
    @AppStorage(AppStoreCtl.preferredKey) private var preferAppStoreCtl = false
    @State private var songError: String?
    @State private var confirmReset = false
    @State private var showPairingImporter = false
    @State private var importNotice: String?
    @State private var resetError: String?

    /// Clear the floating tab pill so footer status rows aren’t clipped.
    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 28
    }

    private var busy: Bool { manager.isBusy || installer.isActive }
    private static let onIOS27 = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)
    )

    private var accent: Color { themeManager.accentColor }
    private var accent2: Color { accent.opacity(0.75) }
    private var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .leading, endPoint: .trailing)
    }
    private var panel: Color { Color(.secondarySystemBackground).opacity(0.92) }
    private var hairline: Color { Color.primary.opacity(0.08) }
    private var linked: Bool { manager.phase == .ready || manager.phase == .configured }

    private var deviceModel: String {
        var u = utsname(); _ = uname(&u)
        let id = withUnsafePointer(to: &u.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        let map = [
            "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13",
            "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus", "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus", "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus",
            "iPhone17,5": "iPhone 16e", "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17",
            "iPhone18,4": "iPhone Air"
        ]
        return map[id] ?? UIDevice.current.model
    }

    var body: some View {
        dashboard
            .confirmationDialog("Forget this device's saved pairing?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Forget Pairing", role: .destructive) { Task { await manager.resetPairing() } }
            } message: {
                Text("The next native install will ask you to pair again.")
            }
            .fileImporter(
                isPresented: $showPairingImporter,
                allowedContentTypes: [.propertyList, .data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        try importLegacyPairing(from: url)
                        importNotice = "Pairing file imported for Manual Setup."
                        resetError = nil
                    } catch {
                        resetError = error.localizedDescription
                        importNotice = nil
                    }
                case .failure(let error):
                    resetError = error.localizedDescription
                }
            }
            .onAppear {
                method = InstallMethod.current
                if chunkMB == 0 {
                    let legacy = UserDefaults.standard.integer(forKey: "AirShare.uploadChunkMB")
                    chunkMB = [1, 2, 4, 8, 16].contains(legacy) ? legacy : 4
                }
                AppAutoUpdater.shared.autoCheckIfDue()
                // Hide + clear Prefer for plain App Store / sideload installs.
                if AppStoreCtl.isSupportedHost {
                    appStoreCtl.refresh()
                } else if preferAppStoreCtl {
                    preferAppStoreCtl = false
                    appStoreCtl.isPreferred = false
                }
            }
            .onChangeCompat(of: method) { newValue in
                InstallMethod.setCurrent(newValue)
            }
    }

    // MARK: Dashboard

    private var dashboard: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                heroCard
                if !Self.onIOS27 { upgradeCard }
                if !linked || manager.setupNotice != nil || installer.job != nil { setupCard }
                methodCard
                if AppStoreCtl.isSupportedHost {
                    appStoreCtlCard
                }
                chunkCard
                keepAliveCard
                locationKeepAliveCard
                autoInstallCard
                cellularNativeCard
                songCard
                StorageCleanCard()
                    .environmentObject(themeManager)
                actionGrid
                lastInstallCard
                tipCard
                footerCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, tabBottomClearance)
            .padding(.top, 6)
        }
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold))
                        Text("Settings").font(.system(size: 16, weight: .semibold))
                    }.foregroundStyle(accent).frame(minHeight: 44)
                }
                Spacer()
                Image("AppLogo").resizable().scaledToFit().frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: accent.opacity(0.45), radius: 10)
            }
            Text("Connection\nController").font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(.primary).lineSpacing(-2)
            Text("Your local VPN, device pairing and the route native installs travel.")
                .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: 290, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func panelBox<C: View>(radius: CGFloat = 22, stroke: Color? = nil, glow: Bool = false, pad: CGFloat = 16,
                                   @ViewBuilder _ c: () -> C) -> some View {
        c().padding(pad).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(panel))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(stroke ?? hairline, lineWidth: 1))
            .shadow(color: glow ? accent.opacity(0.18) : .clear, radius: 14)
    }

    private var heroCard: some View {
        VStack(spacing: 18) {
            HStack(spacing: 14) {
                PhoneIcon(height: 92, accent: accent)
                    .shadow(color: accent.opacity(0.4), radius: 14, y: 6)
                    .frame(width: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(deviceModel).font(.system(size: 21, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
                    Text("iOS \(UIDevice.current.systemVersion) · Developer Mode").font(.footnote).foregroundStyle(.secondary)
                    HStack(spacing: 7) {
                        Circle().fill(linked ? Color.green : Color.orange).frame(width: 8, height: 8)
                            .overlay(Circle().stroke((linked ? Color.green : Color.orange).opacity(0.25), lineWidth: 4))
                        Text(linked ? "Connected" : "Not connected").font(.footnote.weight(.semibold))
                            .foregroundStyle(linked ? Color.green : Color.orange)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill((linked ? Color.green : Color.orange).opacity(0.12)))
                    .overlay(Capsule().stroke((linked ? Color.green : Color.orange).opacity(0.35), lineWidth: 1))
                    .padding(.top, 5)
                }
                Spacer(minLength: 0)
            }
            pipeline
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(LinearGradient(colors: [accent.opacity(0.12), panel],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var pipeline: some View {
        ZStack(alignment: .top) {
            GeometryReader { g in
                let inset = g.size.width / 8
                Capsule().fill(accentGradient).frame(height: 3)
                    .padding(.horizontal, inset).offset(y: 21)
                    .opacity(linked ? 1 : 0.25)
            }
            .frame(height: 44)
            HStack(alignment: .top, spacing: 0) {
                node("link", "Pairing", linked ? "Active" : "None")
                node("shield.fill", "VPN", linked ? "Running" : "Stopped")
                node("wifi", "Tunnel", linked ? "Connected" : "Idle")
                node("iphone", "Device", linked ? "Reachable" : "Unknown")
            }
        }
    }

    private func node(_ icon: String, _ title: String, _ value: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: 19, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(linked ? accent : Color.primary.opacity(0.12), lineWidth: 1.5))
            VStack(spacing: 2) {
                Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.primary)
                Text(value).font(.system(size: 11.5)).foregroundStyle(linked ? Color.green : Color.orange).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var upgradeCard: some View {
        panelBox(stroke: accent.opacity(0.6), glow: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 22)).foregroundStyle(accent)
                    Text("Update to iOS 27 for native installs").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.primary)
                }
                Text("This phone is on iOS \(UIDevice.current.systemVersion). On iOS 27, AirShare installs apps straight to the phone with no install link or prompt, finishes in the background, and keeps your apps updated automatically.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var setupCard: some View {
        panelBox {
            VStack(alignment: .leading, spacing: 10) {
                switch manager.phase {
                case .pairing:
                    if let pin = pairing.pin {
                        Text("Pairing code").font(.caption).foregroundStyle(.secondary)
                        Text(pin).font(.system(size: 34, weight: .bold, design: .monospaced)).foregroundStyle(accent)
                        Text("Enter it in Settings › Privacy & Security › Developer Mode › Pair with AirShare.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("Open Settings › Privacy & Security › Developer Mode and choose Pair with AirShare…")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    Button("Cancel Setup", role: .destructive) { manager.cancelSetup() }
                case .connecting:
                    HStack { ProgressView(); Text("Connecting to this device…").foregroundStyle(.primary) }
                    Text("Allow the VPN configuration if iOS asks.").font(.footnote).foregroundStyle(.secondary)
                    Button("Cancel Setup", role: .destructive) { manager.cancelSetup() }
                case .failed(let message):
                    Text(message).font(.footnote).foregroundStyle(.red)
                    Button("Retry Setup") { Task { await manager.setUp() } }.disabled(busy || !Self.onIOS27)
                case .idle:
                    if LocalDeviceVPN.extensionBundleIdentifier == nil {
                        Text("This build does not embed the local VPN extension. Use OTA, or install a build that includes APPDeviceTunnel.")
                            .font(.footnote).foregroundStyle(.orange)
                    } else if !Self.onIOS27 {
                        Text("On-device pairing needs iOS 27+. You're on iOS \(UIDevice.current.systemVersion). Use OTA until then.")
                            .font(.footnote).foregroundStyle(.orange)
                    } else {
                        Text("Not set up yet. Tap Setup below.").font(.footnote).foregroundStyle(.secondary)
                    }
                default: EmptyView()
                }
                if let notice = manager.setupNotice { Text(notice).font(.footnote).foregroundStyle(.orange) }
                if let job = installer.job {
                    Text("\(job.name) — \(installer.stage.label)").font(.footnote).foregroundStyle(.primary)
                }
                if let resetError { Text(resetError).font(.caption).foregroundStyle(.red) }
                if let importNotice { Text(importNotice).font(.caption).foregroundStyle(accent) }
            }
            .tint(accent)
        }
    }

    private var methodCard: some View {
        panelBox(stroke: accent.opacity(0.4), glow: true) {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink { connectionDetail } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Install method").font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
                            Text(manager.mode == .builtIn ? "Built-in connection & pairing" : "Manual setup")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HStack(spacing: 0) {
                    segment("Native", on: method == .native) { method = .native }
                    segment("OTA", on: method != .native) { method = .ota }
                }
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(hairline, lineWidth: 1))
                .disabled(busy)
                Text(method == .native
                     ? (linked ? "Paired and ready — installs go straight to this device with no Apple prompt."
                               : "Pair this device to enable native installs with no Apple prompt.")
                     : "Serves the signed IPA over HTTPS and hands iOS an itms-services link.")
                    .font(.footnote).foregroundStyle(.primary.opacity(0.8))
            }
        }
    }

    /// Only rendered when `AppStoreCtl.isSupportedHost` (jailbreak / Dopamine / TrollStore).
    private var appStoreCtlCard: some View {
        let available = appStoreCtl.isAvailable
        let jailbroken = EnvironmentDetector.shared.isJailbroken
        return panelBox(stroke: available ? accent.opacity(0.35) : hairline, glow: available) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(available ? accent : Color.secondary)
                        .frame(width: 38, height: 38)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("appstorectl_title".localized)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(available
                             ? (appStoreCtl.versionText.map { "appstorectl_found".localized + " · \($0)" }
                                ?? "appstorectl_found".localized)
                             : (jailbroken ? "appstorectl_missing_jb".localized : "appstorectl_missing".localized))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button {
                        appStoreCtl.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }

                Toggle(isOn: $preferAppStoreCtl) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("appstorectl_prefer".localized)
                            .font(.system(size: 14, weight: .semibold))
                        Text("appstorectl_prefer_hint".localized)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(accent)
                .onChangeCompat(of: preferAppStoreCtl) { enabled in
                    if enabled { appStoreCtl.refresh() }
                }

                Text("appstorectl_hint".localized)
                    .font(.footnote)
                    .foregroundStyle(.primary.opacity(0.8))

                Link(destination: AppStoreCtl.projectURL) {
                    HStack(spacing: 6) {
                        Image(systemName: "link")
                        Text("appstorectl_learn".localized)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                }
            }
        }
    }

    private func segment(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .bold))
                .foregroundStyle(on ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(on ? AnyShapeStyle(accentGradient) : AnyShapeStyle(Color.clear)))
        }
        .buttonStyle(.plain)
    }

    private func tile<C: View>(icon: String, title: String, subtitle: String, tint: Color? = nil, titleTint: Color = .primary,
                               fill: Color? = nil, border: Color? = nil, @ViewBuilder badge: () -> C) -> some View {
        let tint = tint ?? accent
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.15)))
                Spacer(minLength: 0)
                badge()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(titleTint)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(fill ?? panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(border ?? hairline, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private var actionGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: cols, spacing: 10) {
            Button { Task { await manager.setUp() } } label: {
                tile(icon: "bolt.fill", title: "Setup", subtitle: "Pair & configure VPN") { EmptyView() }
            }
            .buttonStyle(.plain)
            // Same gate as AirShare PairHomeView: busy or pre-iOS 27.
            .disabled(busy || !Self.onIOS27)
            .opacity(Self.onIOS27 ? 1 : 0.55)

            NavigationLink { restoreDetail } label: {
                tile(icon: "arrow.triangle.2.circlepath", title: "Restore VPN", subtitle: "Quick reconnect") { EmptyView() }
            }.buttonStyle(.plain)

            NavigationLink { updatesDetail } label: {
                tile(icon: "arrow.down.circle", title: "App updates", subtitle: "Skip · roll back · re-sign") {
                    Text(autoApps ? "Auto on" : "Auto off").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(autoApps ? Color.green : Color.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Capsule().fill((autoApps ? Color.green : Color.primary).opacity(0.12)))
                }
            }.buttonStyle(.plain)

            NavigationLink {
                InstalledAppsScreen().environmentObject(themeManager)
            } label: {
                tile(icon: "trash.square", title: "Installed apps", subtitle: "Uninstall from this device") { EmptyView() }
            }.buttonStyle(.plain)

            Button { confirmReset = true } label: {
                tile(icon: "trash", title: "Forget pairing", subtitle: "Remove record",
                     tint: Color(red: 1, green: 0.42, blue: 0.38), titleTint: Color(red: 1, green: 0.42, blue: 0.38),
                     fill: Color.red.opacity(0.08), border: Color.red.opacity(0.22)) { EmptyView() }
            }.buttonStyle(.plain).disabled(busy || manager.mode != .builtIn)
        }
    }

    private var lastInstallCard: some View {
        let t = installer.timings
        let total = t.reduce(0) { $0 + $1.seconds }
        let colors: [String: Color] = [
            "Pack": Color(red: 0.6, green: 0.85, blue: 1),
            "Connect": Color(red: 1, green: 0.82, blue: 0.37),
            "Upload": accent,
            "Install": Color(red: 1, green: 0.48, blue: 0.35)
        ]
        return panelBox {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Last install").font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
                    Spacer()
                    if t.isEmpty {
                        Text("No installs yet").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        (Text(String(format: "%.1f", total)).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundColor(accent)
                         + Text(" s").font(.footnote.weight(.semibold)).foregroundColor(.secondary))
                    }
                }
                GeometryReader { g in
                    HStack(spacing: 3) {
                        ForEach(Array(t.enumerated()), id: \.offset) { _, item in
                            Capsule().fill(colors[item.label] ?? accent)
                                .frame(width: max(6, (g.size.width - CGFloat(max(t.count - 1, 0)) * 3) * CGFloat(item.seconds / max(total, 0.001))))
                        }
                        if t.isEmpty { Capsule().fill(Color.primary.opacity(0.07)) }
                    }
                }
                .frame(height: 12)
                if !t.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Array(t.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Circle().fill(colors[item.label] ?? accent).frame(width: 8, height: 8)
                                    Text(item.label).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(String(format: "%.1f s", item.seconds)).font(.system(size: 16, weight: .bold)).foregroundStyle(.primary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private var chunkCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up").font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Upload chunk size").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                Text("Bigger = fewer round trips, more memory").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Picker("", selection: $chunkMB) {
                ForEach([1, 2, 4, 8, 16], id: \.self) { Text("\($0) MB").tag($0) }
            }
            .pickerStyle(.menu).tint(accent).disabled(busy)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var songCard: some View {
        let hasSong = !songTitle.isEmpty && BackgroundKeepAlive.songURL != nil
        return HStack(spacing: 12) {
            Image(systemName: "music.note").font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Install song").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                Text(songError ?? (!hasSong ? "Pick a song to play while apps install"
                                   : (keepAlive ? songTitle : "Turn on “Finish installs in background” to hear it")))
                    .font(.system(size: 12)).foregroundStyle(songError == nil ? Color.secondary : Color.red).lineLimit(2)
            }
            Spacer(minLength: 4)
            if !hasSong {
                Button { chooseSong() } label: {
                    Text("Choose").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7).background(accent).clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Menu {
                    Button { keepAliveEngine.togglePreview() } label: {
                        Label(keepAliveEngine.isPreviewing ? "Stop preview" : "Preview",
                              systemImage: keepAliveEngine.isPreviewing ? "stop.fill" : "play.fill")
                    }
                    .disabled(keepAliveEngine.isHolding)
                    Button { chooseSong() } label: { Label("Change song", systemImage: "arrow.triangle.2.circlepath") }
                    Button(role: .destructive) { keepAliveEngine.removeSong(); songError = nil } label: {
                        Label("Remove", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle.fill").font(.system(size: 24)).foregroundStyle(accent)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private func chooseSong() {
        DocumentPickerPresenter.pickAudio { url in
            guard let url else { return }
            do { try BackgroundKeepAlive.shared.setSong(from: url); songError = nil }
            catch { songError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }

    private var keepAliveCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.stars.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Finish installs in background").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                Text("Leave FairDump mid-install. Progress shows as a notification.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $keepAlive).labelsHidden().tint(accent)
                .onChange(of: keepAlive) { on in
                    if on, RemoteDecryptWorker.isEnabled {
                        RemoteDecryptWorker.shared.setEnabled(true)
                    } else if !on {
                        BackgroundKeepAlive.shared.end(BackgroundKeepAlive.webDecryptHoldID)
                        locationKeepAlive = false
                        BackgroundKeepAlive.shared.refreshLocationPulse()
                    }
                }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var locationKeepAliveCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "location.north.line.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Location keep-alive").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                Text("Ultra-low-power location pulse while installs/decrypts run").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $locationKeepAlive).labelsHidden().tint(accent)
                .disabled(!keepAlive)
                .onChange(of: locationKeepAlive) { _ in
                    BackgroundKeepAlive.shared.refreshLocationPulse()
                }
        }
        .padding(14)
        .opacity(keepAlive ? 1 : 0.45)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var autoInstallCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.app.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Auto-install after sign").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                Text("Synced with Sign sheet · prompt install when signing finishes").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $autoInstallAfterSign).labelsHidden().tint(accent)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var cellularNativeCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Cellular native install").font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                Text("Keep the local VPN session when you’re on data — no airplane mode").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $cellularNativeInstall).labelsHidden().tint(accent)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private var tipCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "lightbulb").font(.system(size: 17, weight: .semibold)).foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
            (Text("Keep it healthy. ").bold().foregroundColor(.primary)
             + Text("Re-pair if the device changes or Developer Mode resets.").foregroundColor(.primary.opacity(0.8)))
                .font(.system(size: 12.5))
            Spacer(minLength: 4)
            NavigationLink { guideDetail } label: {
                Text("Guide").font(.system(size: 13, weight: .bold)).foregroundStyle(accent).frame(minHeight: 44)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(LinearGradient(colors: [accent.opacity(0.2), panel], startPoint: .leading, endPoint: .trailing)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(accent.opacity(0.28), lineWidth: 1))
    }

    private var footerCard: some View {
        HStack(alignment: .top, spacing: 0) {
            footerItem(linked ? "Device online" : "Device offline", manager.mode == .builtIn ? "Built-in pairing" : "Manual pairing")
            Rectangle().fill(hairline).frame(width: 1).padding(.vertical, 2)
            footerItem(linked ? "VPN tunnel active" : "VPN tunnel idle", "Local · 127.0.0.1").padding(.leading, 16)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(hairline, lineWidth: 1))
    }

    private func footerItem(_ title: String, _ sub: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(linked ? Color.green : Color.orange).frame(width: 10, height: 10).padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(.primary)
                Text(sub).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Detail pages

    private var connectionDetail: some View {
        ConnectionTableScreen(title: "Connection", accent: accent) {
            Section {
                Picker(selection: $method) {
                    Label("OTA · itms-services", systemImage: "globe").tag(InstallMethod.ota)
                    Label("Native · built-in VPN", systemImage: "iphone.and.arrow.forward").tag(InstallMethod.native)
                } label: {
                    Label("Install method", systemImage: "arrow.down.app.fill")
                }
                .pickerStyle(.menu).disabled(busy)
                ConnectionNote(text: method == .native
                      ? "Installs straight to this device over a local VPN and a device pairing — no domain, TLS cert or itms-services prompt. Needs a build signed with a profile that allows Network Extensions (packet-tunnel-provider)."
                      : "Serves the signed IPA from the on-device HTTPS server and hands iOS an itms-services link.")
            }
            Section {
                Picker(selection: $manager.mode) {
                    ForEach(DeviceConnectionMode.allCases) { Text($0.title).tag($0) }
                } label: {
                    Label("Connection", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .pickerStyle(.menu).disabled(busy)
                ConnectionNote(text: manager.mode == .builtIn
                      ? "Built-in manages a local VPN inside AirShare. Creating a pairing on-device needs iOS 27+, Developer Mode and Local Network access. The VPN may replace another active VPN."
                      : "Manual uses an imported pairingFile.plist in AirShare's Documents folder and your own local VPN.")
                if manager.mode == .manual {
                    Button("Import pairingFile.plist") { showPairingImporter = true }
                }
            }
            Section { statusRows }
        }
    }

    private var restoreDetail: some View {
        ConnectionTableScreen(title: "Restore VPN", accent: accent) { reconnectSection }
    }

    private var updatesDetail: some View {
        ConnectionTableScreen(title: "App Updates", accent: accent) { appUpdateSection }
    }

    private var guideDetail: some View {
        ConnectionTableScreen(title: "Guide", accent: accent) {
            Section {
                ConnectionNote(text: "1. Turn on Developer Mode (Settings › Privacy & Security).\n2. Tap Setup Connection and allow the VPN configuration.\n3. Enter the pairing code shown here in Settings › Privacy & Security › Developer Mode › Pair with AirShare.\n4. Pick Native as the install method.\n\nRe-pair if you change devices, Developer Mode resets, or the tunnel stops responding (Forget Pairing, then Setup).")
            }
        }
    }

    @ViewBuilder private var statusRows: some View {
        if let notice = manager.setupNotice { ConnectionNote(text: notice, tint: .orange) }
        switch manager.phase {
        case .pairing:
            if let pin = pairing.pin {
                ConnectionRow(k: "Pairing code", v: pin, tint: accent)
                ConnectionNote(text: "Enter this code in Settings › Privacy & Security › Developer Mode › Pair with AirShare.")
            } else {
                ConnectionStatusRow(ok: false, text: "Open Settings › Privacy & Security › Developer Mode and choose Pair with AirShare…")
            }
            ConnectionButton(title: "Cancel Setup", icon: "xmark.circle", role: .destructive, accent: accent) { manager.cancelSetup() }
        case .connecting:
            ConnectionButton(title: "Connecting to this device…", icon: "bolt.horizontal", busy: true, accent: accent) {}
            ConnectionNote(text: "Allow the VPN configuration if iOS asks.")
            ConnectionButton(title: "Cancel Setup", icon: "xmark.circle", role: .destructive, accent: accent) { manager.cancelSetup() }
        case .failed(let message):
            ConnectionStatusRow(ok: false, text: message)
            ConnectionButton(title: "Retry Setup", icon: "arrow.clockwise", enabled: !busy && Self.onIOS27, accent: accent) {
                Task { await manager.setUp() }
            }
        case .ready:
            ConnectionStatusRow(ok: true, text: "Connected")
        case .configured:
            ConnectionStatusRow(ok: true, text: "Setup complete — AirShare reconnects automatically on install.")
        case .idle:
            ConnectionButton(
                title: "Set Up Connection",
                icon: "bolt.horizontal.circle.fill",
                enabled: !busy && Self.onIOS27,
                accent: accent
            ) {
                Task { await manager.setUp() }
            }
            if !Self.onIOS27 {
                ConnectionNote(text: "On-device pairing needs iOS 27+. Use OTA until then.", tint: .orange)
            } else {
                ConnectionNote(text: "AirShare also connects automatically on the first native install.")
            }
        }
        if let job = installer.job {
            ConnectionRow(k: job.name, v: installer.stage.label)
        }
    }

    @ViewBuilder private var reconnectSection: some View {
        Section {
            Toggle(isOn: $reconnectOn) {
                Label("Reconnect VPN after install", systemImage: "arrow.triangle.2.circlepath")
            }
            .tint(accent)
            .onChangeCompat(of: reconnectOn) { on in
                if on { Task { await reconnect.requestNotificationPermission() } } else { reconnect.disable() }
            }
            if reconnectOn {
                Picker(selection: $presentation) {
                    ForEach(VPNReconnectPresentation.allCases) { Text($0.title).tag($0.rawValue) }
                } label: { Text("Method") }
                .pickerStyle(.menu)
                ConnectionField(label: "Shortcut", text: $shortcutName, placeholder: VPNReconnectCoordinator.defaultShortcutName)
                ConnectionButton(
                    title: presentation == VPNReconnectPresentation.shareSheet.rawValue ? "Test Share Sheet" : "Test Shortcut",
                    icon: "play.circle",
                    enabled: manager.canReconnectVPN && !installer.isActive &&
                        !shortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    accent: accent
                ) {
                    Task { await manager.testVPNReconnectShortcut() }
                }
                if reconnect.pendingShortcutName != nil {
                    ConnectionButton(title: "Reconnect VPN", icon: "network",
                                     enabled: manager.canReconnectVPN && !installer.isActive, accent: accent) {
                        Task { await reconnect.runPendingShortcut() }
                    }
                }
                if let notice = reconnect.notice { ConnectionNote(text: notice) }
            }
            ConnectionNote(text: "Create a shortcut (default name “Restore Tailscale”) with your VPN's Connect action, enable Show in Share Sheet and allow Text input. AirShare offers it after all device work ends and its local VPN disconnects.")
        } header: {
            Text("Restore your VPN").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
    }

    private var activeCertLine: String? {
        guard let c = SigningStore.shared.selectedCertificate else { return nil }
        if let exp = c.expiresAt {
            let days = Calendar.current.dateComponents([.day], from: Date(), to: exp).day ?? 0
            return days >= 0 ? "\(c.displayName) · expires in \(days) day\(days == 1 ? "" : "s")" : "\(c.displayName) · expired"
        }
        return c.displayName
    }

    @ViewBuilder private var appUpdateSection: some View {
        Section {
            Toggle(isOn: $autoApps) {
                Label("Auto-update my apps", systemImage: "arrow.triangle.2.circlepath.circle.fill")
            }
            .tint(accent)
            Toggle(isOn: $wifiOnly) {
                Label("Wi-Fi only", systemImage: "wifi")
            }
            .tint(accent)
            Toggle(isOn: $chargingOnly) {
                Label("Only while charging", systemImage: "bolt.fill")
            }
            .tint(accent)
            Toggle(isOn: $certRefresh) {
                Label("Re-sign when certificate changes", systemImage: "checkmark.seal.fill")
            }
            .tint(accent)
            ConnectionButton(title: "Refresh All", icon: "arrow.clockwise.circle.fill", busy: appUpdater.busy,
                             enabled: !appUpdater.busy && !installer.isActive, accent: accent) { appUpdater.refreshAll() }
            ConnectionButton(title: "Check for Updates", icon: "magnifyingglass", busy: appUpdater.busy,
                             enabled: !appUpdater.busy && !installer.isActive, accent: accent) { appUpdater.checkOnly() }
            ConnectionButton(title: "Update Apps Now", icon: "arrow.down.app", busy: appUpdater.busy,
                             enabled: !appUpdater.busy && !installer.isActive, accent: accent) { appUpdater.updateNow() }
            ConnectionButton(title: "Re-sign Apps With Active Certificate", icon: "arrow.triangle.2.circlepath",
                             busy: appUpdater.busy, enabled: !appUpdater.busy && !installer.isActive, accent: accent) {
                appUpdater.refreshCertificates()
            }
            ConnectionButton(title: "Track Apps I've Signed", icon: "plus.circle",
                             enabled: !appUpdater.busy, accent: accent) { appUpdater.trackSignedApps() }
            if let line = activeCertLine { ConnectionNote(text: "Active certificate: " + line) }
            if !appUpdater.status.isEmpty { ConnectionNote(text: appUpdater.status) }
            ForEach(appUpdater.tracked) { app in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name).foregroundStyle(.primary).lineLimit(1)
                            Text("v\(app.version) · \(app.bundleID)").font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                            if let v = appUpdater.available[app.bundleID] {
                                Text(app.skipped == v ? "v\(v) skipped" : "v\(v) available")
                                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
                            }
                        }
                        Spacer()
                        Button { appUpdater.untrack(app) } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(spacing: 14) {
                        Toggle("Auto", isOn: Binding(get: { app.isAuto }, set: { appUpdater.setAuto($0, for: app) }))
                            .toggleStyle(.switch).tint(accent).labelsHidden()
                        Text("Auto").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if appUpdater.available[app.bundleID] != nil {
                            Button("Update") { appUpdater.update(app) }.disabled(appUpdater.busy || installer.isActive)
                            if app.skipped != appUpdater.available[app.bundleID] {
                                Button("Skip") { appUpdater.skip(app) }.disabled(appUpdater.busy)
                            }
                        }
                        if let prev = appUpdater.rollbackTarget(for: app) {
                            Button("Roll back to v\(prev.version)") { appUpdater.rollBack(app) }
                                .disabled(appUpdater.busy || installer.isActive)
                        }
                    }
                    .font(.caption.weight(.semibold)).buttonStyle(.borderless).tint(accent)
                }
            }
            ConnectionNote(text: appUpdater.tracked.isEmpty
                  ? "No tracked apps yet. Apps you install with Native are added automatically."
                  : "Automatic checks run when you open AirShare (at most every 30 minutes) and only for apps with Auto on. Wi-Fi / charging limits apply to automatic checks only. Rolling back skips the newer version.")
        } header: {
            Text("App updates").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
    }

    private func importLegacyPairing(from url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        _ = try PropertyListSerialization.propertyList(from: data, format: nil)
        let dest = URL(fileURLWithPath: DeviceInstallationManager.legacyPairingPath)
        try FileManager.default.createDirectory(
            at: dest.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: dest, options: .atomic)
    }
}

// MARK: - Detail chrome (AirShare TableScreen / T* helpers)

private struct ConnectionTableScreen<Content: View>: View {
    let title: String
    let accent: Color
    @ViewBuilder var content: Content

    var body: some View {
        List { content }
            .listStyle(.insetGrouped)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .tint(accent)
    }
}

private struct ConnectionRow: View {
    let k: String; let v: String
    var tint: Color = .primary
    var body: some View {
        HStack {
            Text(k).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(v).font(.system(size: 15, design: .monospaced)).foregroundStyle(tint)
                .lineLimit(1).truncationMode(.middle).multilineTextAlignment(.trailing)
        }
    }
}

private struct ConnectionStatusRow: View {
    let ok: Bool; let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.shield.fill" : "exclamationmark.shield.fill").foregroundStyle(ok ? .green : .orange)
            Text(text).font(.subheadline).foregroundStyle(ok ? .green : .orange)
        }
    }
}

private struct ConnectionButton: View {
    let title: String; let icon: String
    var role: ButtonRole? = nil
    var busy = false
    var enabled = true
    var accent: Color
    let action: () -> Void
    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 12) {
                if busy { ProgressView().tint(accent) } else { Image(systemName: icon) }
                Text(title).fontWeight(.semibold)
                Spacer()
            }
            .foregroundStyle(role == .destructive ? .red : (enabled ? accent : Color.secondary))
        }
        .disabled(busy || !enabled)
    }
}

private struct ConnectionField: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .multilineTextAlignment(.trailing).foregroundStyle(.primary)
                .font(.system(size: 15, design: .monospaced))
        }
    }
}

private struct ConnectionNote: View {
    let text: String
    var tint: Color = .secondary
    var body: some View {
        Text(text).font(.caption).foregroundStyle(tint)
            .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 6, trailing: 4))
    }
}
