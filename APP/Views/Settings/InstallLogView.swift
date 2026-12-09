import SwiftUI

/// Sideload fingerprint / AS License log + per-event activity cards.
struct InstallLogView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var store = InstallFingerprintStore.shared
    @ObservedObject private var activity = ActivityLogStore.shared

    @State private var showPrivileges = false
    @State private var showFingerprint = false
    @State private var copiedBanner = false
    @State private var kindFilter: ActivityKind? = nil

    private var filteredEvents: [ActivityEvent] {
        guard let kindFilter else { return activity.events }
        return activity.events.filter { $0.kind == kindFilter }
    }

    var body: some View {
        List {
            licenseSection

            Section {
                if filteredEvents.isEmpty {
                    Text("activity_empty".localized)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    ForEach(filteredEvents) { event in
                        activityRow(event)
                    }
                }
            } header: {
                activityHeader
            } footer: {
                Text("activity_footer".localized)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background {
            ContentCanvasBackground()
                .environmentObject(themeManager)
        }
        .navigationTitle("unl_install_log_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showPrivileges = true
                    } label: {
                        Label("unl_role_section".localized, systemImage: "person.badge.shield.checkmark.fill")
                    }
                    Button {
                        showFingerprint = true
                    } label: {
                        Label("unl_log_section".localized, systemImage: "touchid")
                    }
                    Button(role: .destructive) {
                        activity.clear()
                    } label: {
                        Label("activity_clear".localized, systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showPrivileges) {
            NavigationStack {
                UnLPrivilegesDetailView()
                    .environmentObject(themeManager)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("done".localized) { showPrivileges = false }
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showFingerprint) {
            NavigationStack {
                UnLFingerprintDetailView()
                    .environmentObject(themeManager)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("done".localized) { showFingerprint = false }
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
        .task {
            await store.refreshPrivilegeFromServer()
        }
    }

    // MARK: - License card

    private var licenseSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Text("unl_code_title".localized)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Spacer(minLength: 8)
                    Button {
                        showFingerprint = true
                    } label: {
                        Image(systemName: "touchid")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(themeManager.accentColor)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("unl_log_section".localized)
                }

                Text(store.code)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)

                HStack(spacing: 10) {
                    Button {
                        store.copyCode()
                        flashCopied()
                    } label: {
                        Label("unl_copy_code".localized, systemImage: "doc.on.doc")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(themeManager.accentColor)

                    Button {
                        copyCombinedLog()
                        flashCopied()
                    } label: {
                        Label("unl_copy_log".localized, systemImage: "list.bullet.rectangle")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                }

                if copiedBanner {
                    Text("unl_copied".localized)
                        .font(.caption)
                        .foregroundStyle(themeManager.accentColor)
                        .transition(.opacity)
                }
            }
            .padding(.vertical, 4)
        } footer: {
            Text("unl_code_footer".localized)
        }
    }

    private var activityHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("activity_section".localized)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(nil, label: "activity_filter_all".localized)
                    ForEach(ActivityKind.allCases) { kind in
                        filterChip(kind, label: kind.title)
                    }
                }
            }
        }
        .textCase(nil)
    }

    private func filterChip(_ kind: ActivityKind?, label: String) -> some View {
        let on = kindFilter == kind
        return Button {
            kindFilter = kind
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(on ? Color.black : Color.secondary)
                .background(on ? themeManager.accentColor : Color.white.opacity(0.08))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func activityRow(_ event: ActivityEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: event.kind.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(event.level.color == .secondary
                                     ? themeManager.accentColor
                                     : event.level.color)
                Text(event.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(Self.timeString(event.date))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if !event.detail.isEmpty {
                Text(event.detail)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !event.meta.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(event.meta.keys.sorted(), id: \.self) { key in
                        if let value = event.meta[key], !value.isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                Text(key)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 72, alignment: .leading)
                                Text(value)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
            if !event.transcript.isEmpty {
                Text(event.transcript)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.75))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.white.opacity(0.06))
    }

    private func copyCombinedLog() {
        let fingerprint = store.log.displayLines
            .map { "\($0.0): \($0.1)" }
            .joined(separator: "\n")
        let privilege = "Role: \(store.privilege.title)"
            + (store.privilegeNote.map { "\nNote: \($0)" } ?? "")
        let body = """
        === AS License ===
        \(store.code)

        === Privileges ===
        \(privilege)

        === Fingerprint ===
        \(fingerprint)

        === Activity ===
        \(activity.exportText)
        """
        UIPasteboard.general.string = DiagnosticRedactor.sanitize(
            body,
            secrets: [store.code].filter { !$0.isEmpty }
        )
    }

    private func flashCopied() {
        withAnimation { copiedBanner = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation { copiedBanner = false }
        }
    }

    private static func timeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d HH:mm:ss"
        return f.string(from: date)
    }
}

// MARK: - Privilege controller

struct UnLPrivilegesDetailView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var store = InstallFingerprintStore.shared
    @State private var refreshing = false

    var body: some View {
        List {
            Section {
                HStack {
                    Text("unl_role_current".localized)
                    Spacer()
                    Text(store.privilege.title)
                        .foregroundStyle(store.privilege.titleColor)
                        .fontWeight(.semibold)
                }
                UnLPremiumCountdown(compact: false)
                if let note = store.privilegeNote, !note.isEmpty {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task {
                        refreshing = true
                        await store.refreshPrivilegeFromServer()
                        refreshing = false
                        ActivityLogStore.shared.record(
                            kind: .account,
                            level: .info,
                            title: "Privilege refresh",
                            detail: "Role is now \(store.privilege.title)",
                            meta: ["role": store.privilege.rawValue]
                        )
                    }
                } label: {
                    HStack {
                        Text("unl_role_refresh".localized)
                        Spacer()
                        if refreshing { ProgressView() }
                    }
                }
                .disabled(refreshing)
            } header: {
                Text("unl_role_section".localized)
            } footer: {
                Text("unl_role_footer".localized)
            }
        }
        .navigationTitle("unl_role_section".localized)
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refreshPrivilegeFromServer() }
    }
}

// MARK: - Fingerprint controller

struct UnLFingerprintDetailView: View {
    @ObservedObject private var store = InstallFingerprintStore.shared

    var body: some View {
        List {
            Section {
                ForEach(store.log.displayLines, id: \.0) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.0)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(row.1)
                            .font(.system(size: 13, weight: .regular, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("unl_log_section".localized)
            } footer: {
                Text("unl_log_footer".localized)
            }
        }
        .navigationTitle("unl_log_section".localized)
        .navigationBarTitleDisplayMode(.inline)
    }
}
