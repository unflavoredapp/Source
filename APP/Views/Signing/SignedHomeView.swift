import SwiftUI

/// AirShare Signed tab — list of signed IPAs with select / search / action sheet.
struct SignedHomeView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @ObservedObject private var store = SigningHistoryStore.shared

    @State private var search = ""
    @State private var showSearch = false
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var sheetRecord: SigningHistoryRecord?
    @State private var installingID: UUID?
    @State private var errorText: String?
    @State private var iconCache: [UUID: Data] = [:]
    @State private var shareFile: ShareFile?
    @State private var batchBusy = false

    private var floatingTop: Bool { tabBarStyleManager.currentStyle.usesFloatingTopBar }

    private var visibleRecords: [SigningHistoryRecord] {
        store.records.filter { $0.isHidden != true }
    }

    private var entries: [SigningHistoryRecord] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return visibleRecords }
        return visibleRecords.filter {
            $0.displayName.lowercased().contains(q)
                || $0.bundleId.lowercased().contains(q)
                || $0.outputName.lowercased().contains(q)
        }
    }

    private var caption: String {
        if selecting { return "\(selected.count) Selected" }
        return "\(visibleRecords.count) Apps"
    }

    private var topChromeReserve: CGFloat {
        var h: CGFloat = 108
        if showSearch { h += 52 }
        return h
    }

    var body: some View {
        ZStack(alignment: .top) {
            ContentCanvasBackground()
                .environmentObject(themeManager)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    if let errorText {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                    }

                    if visibleRecords.isEmpty {
                        emptyCard
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { idx, record in
                            row(record)
                            if idx < entries.count - 1 {
                                Divider()
                                    .overlay(Color.white.opacity(0.12))
                                    .padding(.leading, 78)
                            }
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, selecting ? 120 : 28)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if floatingTop {
                    Color.clear.frame(height: topChromeReserve)
                }
            }

            if floatingTop {
                VStack(spacing: 0) {
                    signedChrome
                    if showSearch {
                        signedSearchField
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 8)
            }
        }
        .navigationTitle(floatingTop ? "" : "tab_signed".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(floatingTop ? .hidden : .automatic, for: .navigationBar)
        .onAppear { store.refresh(); warmIcons() }
        .onChangeCompat(of: store.records) { _ in warmIcons() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting { batchBar }
        }
        .sheet(item: $sheetRecord) { record in
            AppActionSheet(
                name: record.displayName,
                bundle: record.bundleId.isEmpty ? record.outputName : record.bundleId,
                icon: iconCache[record.id],
                actions: [
                    .init(title: "Install App", icon: "square.and.arrow.down", role: .normal) {
                        sheetRecord = nil
                        Task { await install(record) }
                    },
                    .init(title: "Re-Sign App", icon: "checkmark.seal", role: .normal) {
                        sheetRecord = nil
                        resign(record)
                    },
                    .init(title: "Share", icon: "square.and.arrow.up", role: .normal) {
                        sheetRecord = nil
                        shareFile = ShareFile(url: store.outputURL(for: record))
                    },
                    .init(title: "Delete", icon: "trash", role: .destructive) {
                        sheetRecord = nil
                        _ = store.delete(record)
                        selected.remove(record.id)
                    },
                ]
            )
            .environmentObject(themeManager)
            .presentationDetents([.height(420)])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
        .sheet(item: $shareFile) { file in
            ActivityView(items: [file.url])
        }
    }

    // MARK: - Chrome

    private var signedChrome: some View {
        ChromeTopBar(
            title: "tab_signed".localized,
            leadingSystemImage: FlatChrome.symbol(.theme),
            leadingAction: {
                UISelectionFeedbackGenerator().selectionChanged()
                AccountChromeController.shared.panelShown = false
                ThemePaletteController.shared.panelShown.toggle()
            },
            accountRowCaption: caption,
            showsAccountRow: true,
            centersTitleInZStack: true,
            trailing: {
                HStack(spacing: 18) {
                    if !visibleRecords.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                selecting.toggle()
                                selected = []
                            }
                        } label: {
                            if selecting {
                                Text("Cancel")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(themeManager.accentColor)
                            } else {
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(themeManager.accentColor)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showSearch.toggle()
                            if !showSearch { search = "" }
                        }
                    } label: {
                        Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(themeManager.accentColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("tab_search".localized)
                }
            },
            accountAccessory: {
                SettingsAccountChip()
                    .environmentObject(themeManager)
            }
        )
        .environmentObject(themeManager)
    }

    private var signedSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Nothing signed yet. Library › pick an IPA › Sign.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                SigningHandoff.shared.presentSheet = true
            } label: {
                Label("Sign IPA", systemImage: "plus")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(themeManager.accentColor)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Rows

    private func row(_ record: SigningHistoryRecord) -> some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected.contains(record.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 26))
                    .foregroundStyle(selected.contains(record.id) ? themeManager.accentColor : Color.secondary)
                    .frame(width: 30)
                    .contentShape(Rectangle())
                    .onTapGesture { toggle(record) }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }

            Button {
                if selecting {
                    toggle(record)
                } else {
                    sheetRecord = record
                }
            } label: {
                HStack(spacing: 14) {
                    iconView(for: record)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(record.displayName)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(subtitle(for: record))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("Signed \(signedRelative(record.date))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                    }
                    Spacer(minLength: 8)
                    if installingID == record.id {
                        ProgressView().tint(themeManager.accentColor)
                    } else {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(themeManager.accentColor.opacity(0.95))
                    }
                }
                .padding(.horizontal, selecting ? 0 : 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, selecting ? 16 : 0)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                _ = store.delete(record)
                selected.remove(record.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func iconView(for record: SigningHistoryRecord) -> some View {
        Group {
            if let data = iconCache[record.id], let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(themeManager.accentColor.opacity(0.15))
                    .overlay(
                        Image(systemName: "app.fill")
                            .foregroundStyle(themeManager.accentColor)
                    )
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var batchBar: some View {
        HStack(spacing: 10) {
            Button(selected.count == entries.count ? "Select None" : "Select All") {
                selected = selected.count == entries.count ? [] : Set(entries.map(\.id))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(themeManager.accentColor)
            .frame(minHeight: 48)
            .padding(.horizontal, 6)
            .disabled(batchBusy)

            Button {
                Task { await installSelected() }
            } label: {
                Text(batchBusy
                      ? "Installing…"
                      : (selected.isEmpty ? "Pick apps to install" : "Install \(selected.count) App\(selected.count == 1 ? "" : "s")"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(
                        themeManager.accentColor.opacity(selected.isEmpty || batchBusy ? 0.35 : 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(selected.isEmpty || batchBusy)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: - Actions

    private func toggle(_ record: SigningHistoryRecord) {
        UISelectionFeedbackGenerator().selectionChanged()
        if selected.contains(record.id) {
            selected.remove(record.id)
        } else {
            selected.insert(record.id)
        }
    }

    private func subtitle(for record: SigningHistoryRecord) -> String {
        let version = record.version.isEmpty ? "—" : record.version
        let bundle = record.bundleId.isEmpty ? record.outputName : record.bundleId
        return "\(version) • \(bundle)"
    }

    private func resign(_ record: SigningHistoryRecord) {
        if let source = store.retainedSourceURL(for: record) {
            SigningHandoff.shared.send(source, presentSheet: true)
        } else if store.fileExists(for: record) {
            SigningHandoff.shared.send(store.outputURL(for: record), presentSheet: true)
        } else {
            errorText = "sign_history_file_missing".localized
        }
    }

    private func install(_ record: SigningHistoryRecord, preferNative: Bool = false) async {
        guard store.fileExists(for: record) else {
            errorText = "sign_history_file_missing".localized
            return
        }
        let url = store.outputURL(for: record)
        installingID = record.id
        errorText = nil
        let method = (preferNative && NativeInstaller.isStackReady)
            ? "Native (AirShare / VPN + idevice)"
            : "OTA · SigningInstaller"
        let beforeServer = InstallLog.shared.text
        ActivityLogStore.shared.installEvent(
            name: record.displayName,
            bundleID: record.bundleId,
            version: record.version,
            method: method,
            phase: "Install started",
            detail: url.path,
            extra: [
                "ipa": url.lastPathComponent,
                "cert": record.certificateName ?? "",
                "profile": record.profileName ?? ""
            ]
        )
        do {
            if preferNative, NativeInstaller.isStackReady {
                let info = try SigningIPAInfo.read(url: url)
                try await NativeInstaller.install(
                    ipaURL: url,
                    bundleID: info.bundleIdentifier,
                    name: info.displayName.isEmpty ? info.name : info.displayName,
                    version: info.version
                )
            } else {
                try await SigningInstaller.install(ipaURL: url)
            }
            let afterServer = InstallLog.shared.text
            let delta = Self.logDelta(before: beforeServer, after: afterServer)
            ActivityLogStore.shared.installEvent(
                name: record.displayName,
                bundleID: record.bundleId,
                version: record.version,
                method: method,
                phase: "Install handed off",
                level: .success,
                detail: url.path,
                extra: [
                    "ipa": url.lastPathComponent,
                    "cert": record.certificateName ?? "",
                    "profile": record.profileName ?? ""
                ],
                transcript: delta
            )
            if !preferNative {
                TopBannerPresenter.shared.show(TopBanner(
                    message: "sign_install_handed_off".localized,
                    systemImage: "checkmark.seal.fill"
                ))
            }
        } catch {
            let afterServer = InstallLog.shared.text
            let delta = Self.logDelta(before: beforeServer, after: afterServer)
            ActivityLogStore.shared.installEvent(
                name: record.displayName,
                bundleID: record.bundleId,
                version: record.version,
                method: method,
                phase: "Install failed",
                level: .failure,
                detail: error.localizedDescription,
                transcript: delta.isEmpty ? error.localizedDescription : delta
            )
            errorText = error.localizedDescription
        }
        installingID = nil
    }

    private static func logDelta(before: String, after: String) -> String {
        guard after.hasPrefix(before) else { return after }
        return String(after.dropFirst(before.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func installSelected() async {
        let picked = visibleRecords.filter { selected.contains($0.id) }
        guard !picked.isEmpty else { return }
        batchBusy = true
        errorText = nil
        // Prefer native for sequential batch when the stack is ready — OTA itms
        // handoffs collide if several open at once.
        let useNative = NativeInstaller.isStackReady
        var failures: [String] = []
        for record in picked {
            let before = errorText
            errorText = nil
            await install(record, preferNative: useNative)
            if let err = errorText, !err.isEmpty {
                failures.append("\(record.displayName): \(err)")
                errorText = before
            }
            // Let native cleanup / OTA system sheet settle before the next IPA.
            try? await Task.sleep(nanoseconds: useNative ? 600_000_000 : 1_500_000_000)
        }
        batchBusy = false
        selecting = false
        selected = []
        if failures.isEmpty {
            TopBannerPresenter.shared.show(TopBanner(
                message: "Installed \(picked.count) app\(picked.count == 1 ? "" : "s")",
                systemImage: "checkmark.seal.fill"
            ))
        } else {
            errorText = failures.joined(separator: "\n")
        }
    }

    private func warmIcons() {
        for record in visibleRecords where iconCache[record.id] == nil {
            let url = store.outputURL(for: record)
            guard store.fileExists(for: record) else { continue }
            Task.detached(priority: .utility) {
                let data = (try? SigningIPAInfo.read(url: url))?.iconPNG
                await MainActor.run {
                    if let data { iconCache[record.id] = data }
                }
            }
        }
    }
}

/// AirShare relative wording: "Just now" · "5m ago" · "2h ago" · "3d ago" · short date.
func signedRelative(_ date: Date) -> String {
    let diff = Int(Date().timeIntervalSince(date))
    if diff < 60 { return "Just now" }
    if diff < 3600 { return "\(diff / 60)m ago" }
    if diff < 86400 { return "\(diff / 3600)h ago" }
    if diff < 604_800 { return "\(diff / 86400)d ago" }
    let f = DateFormatter()
    f.dateStyle = .short
    f.timeStyle = .none
    return f.string(from: date)
}
