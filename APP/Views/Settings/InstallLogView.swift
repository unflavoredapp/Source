import SwiftUI

/// Sideload fingerprint / UnL license log — visible to the installer, copyable for support.
struct InstallLogView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @ObservedObject private var store = InstallFingerprintStore.shared
    @State private var refreshing = false
    @State private var copiedBanner = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("unl_code_title".localized)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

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
                            store.copyFullLog()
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
                    }
                } label: {
                    HStack {
                        Text("unl_role_refresh".localized)
                        Spacer()
                        if refreshing {
                            ProgressView()
                        }
                    }
                }
                .disabled(refreshing)
            } header: {
                Text("unl_role_section".localized)
            } footer: {
                Text("unl_role_footer".localized)
            }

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
        .navigationTitle("unl_install_log_title".localized)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.refreshPrivilegeFromServer()
        }
    }

    private func flashCopied() {
        withAnimation { copiedBanner = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation { copiedBanner = false }
        }
    }
}
