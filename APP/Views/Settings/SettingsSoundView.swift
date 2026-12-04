import SwiftUI
import UIKit

struct SettingsSoundView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @EnvironmentObject private var tabBarStyleManager: TabBarStyleManager
    @AppStorage(SoundEffects.enabledKey) private var soundEffects = true
    @State private var enabledSounds: [UISound: Bool] = [:]

    private var tabBottomClearance: CGFloat {
        let config = tabBarStyleManager.activeConfig
        let tabHeight = max(config.height, 60)
        let homeLift = max(ScreenSafeArea.bottom, 10)
        return tabHeight + max(0, config.bottomOffset) + homeLift + 24
    }

    var body: some View {
        List {
            Section {
                Toggle(isOn: $soundEffects) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("sound_effects".localized)
                            Text("sound_effects_master_hint".localized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: soundEffects ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                }
                .tint(themeManager.accentColor)
                .toggleStyle(SoundingToggleStyle())
            } footer: {
                Text("sound_effects_footer".localized)
                    .font(.caption)
            }

            Section {
                ForEach(UISound.allCases) { sound in
                    soundRow(sound)
                        .opacity(soundEffects ? 1 : 0.45)
                        .disabled(!soundEffects)
                }
            } header: {
                Text("sound_library".localized)
            } footer: {
                Text("sound_library_footer".localized)
                    .font(.caption)
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: tabBottomClearance)
        }
        .navigationTitle("settings_sound".localized)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            SoundEffects.prepare()
            reloadEnabledMap()
        }
    }

    private func reloadEnabledMap() {
        enabledSounds = Dictionary(uniqueKeysWithValues: UISound.allCases.map { ($0, SoundEffects.isEnabled($0)) })
    }

    private func soundRow(_ sound: UISound) -> some View {
        HStack(spacing: 12) {
            Image(systemName: sound.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(themeManager.accentColor.opacity(0.85))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(sound.titleKey.localized)
                    .font(.system(size: 15, weight: .medium))
                Text(sound.hintKey.localized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                SoundEffects.preview(sound)
                UISelectionFeedbackGenerator().selectionChanged()
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(themeManager.accentColor)
                    .frame(width: 32, height: 32)
                    .background(themeManager.accentColor.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("sound_preview".localized)

            Toggle(
                "",
                isOn: Binding(
                    get: { enabledSounds[sound] ?? true },
                    set: { enabled in
                        enabledSounds[sound] = enabled
                        SoundEffects.setEnabled(sound, enabled)
                        if enabled { SoundEffects.preview(sound) }
                        else { SoundEffects.preview(.fall) }
                    }
                )
            )
            .labelsHidden()
            .tint(themeManager.accentColor)
            .frame(width: 52)
        }
        .padding(.vertical, 4)
    }
}
