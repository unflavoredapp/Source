import SwiftUI

/// Sideload fingerprint + one continual monospaced feed of everything this install does.
struct InstallLogView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var store = InstallFingerprintStore.shared
    @ObservedObject private var activity = ActivityLogStore.shared

    @State private var showPrivileges = false
    @State private var showFingerprint = false
    @State private var copiedBanner = false

    private var feedText: String {
        activity.fingerprintDocument(
            code: store.code,
            privilegeTitle: store.privilege.title,
            privilegeNote: store.privilegeNote,
            fingerprintLines: store.log.displayLines
        )
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    licenseHeader
                    continualFeed
                        .id("FEED_BOTTOM")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.black.ignoresSafeArea())
            .onChangeCompat(of: activity.events.count) { _ in
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo("FEED_BOTTOM", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("FEED_BOTTOM", anchor: .bottom)
            }
        }
        .navigationTitle("unl_install_log_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        copyCombinedLog()
                        flashCopied()
                    } label: {
                        Label("unl_copy_log".localized, systemImage: "doc.on.doc")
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

    // MARK: - License strip

    private var licenseHeader: some View {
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

                Button {
                    showPrivileges = true
                } label: {
                    Image(systemName: "person.badge.shield.checkmark.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(store.privilege == .standard
                                         ? themeManager.accentColor
                                         : store.privilege.titleColor)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("unl_role_section".localized)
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

            Text("activity_footer".localized)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Continual feed

    private var continualFeed: some View {
        Text(feedAttributed)
            .font(.system(size: 12, weight: .regular, design: .monospaced))
            .foregroundStyle(Color.white.opacity(0.88))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.06), lineWidth: 1))
    }

    /// Render markdown headings / bold / code so DECRYPT vs SIGN blocks pop.
    private var feedAttributed: AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .full
        if let parsed = try? AttributedString(markdown: feedText, options: options) {
            return parsed
        }
        return AttributedString(feedText)
    }

    private func copyCombinedLog() {
        UIPasteboard.general.string = feedText
    }

    private func flashCopied() {
        withAnimation { copiedBanner = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation { copiedBanner = false }
        }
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
