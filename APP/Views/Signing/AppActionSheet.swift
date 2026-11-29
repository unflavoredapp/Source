import SwiftUI

/// AirShare bottom action sheet: icon + bundle header, action rows, footer.
struct AppActionSheet: View {
    struct Action: Identifiable {
        enum Role { case normal, destructive }
        let id = UUID()
        let title: String
        let icon: String
        let role: Role
        let run: () -> Void
    }

    let name: String
    let bundle: String
    let icon: Data?
    let actions: [Action]
    var footer: String = "UNlicense"

    @EnvironmentObject private var themeManager: ThemeManager

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                iconThumb(52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(bundle)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 16)

            VStack(spacing: 12) {
                ForEach(actions) { action in
                    Button(action: action.run) {
                        HStack(spacing: 12) {
                            Image(systemName: action.icon)
                                .font(.system(size: 18))
                                .foregroundStyle(action.role == .destructive ? Color.red : themeManager.accentColor)
                            Text(action.title)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(action.role == .destructive ? Color.red : Color.white)
                            Spacer()
                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(action.role == .destructive ? Color.red : themeManager.accentColor)
                        }
                        .padding(.vertical, 15)
                        .padding(.horizontal, 16)
                        .background(Color(white: 0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)

            Text(footer)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 18)
                .padding(.bottom, 8)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(FlatChrome.canvas.ignoresSafeArea())
    }

    private func iconThumb(_ side: CGFloat) -> some View {
        Group {
            if let icon, let img = UIImage(data: icon) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: side * 0.22)
                    .fill(themeManager.accentColor.opacity(0.15))
                    .overlay(
                        Image(systemName: "app.fill")
                            .foregroundStyle(themeManager.accentColor)
                    )
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.22, style: .continuous))
    }
}
