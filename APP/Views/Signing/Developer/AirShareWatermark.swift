import SwiftUI

struct AirShareWatermark: View {
    var size: CGFloat = 96
    var opacity: Double = 0.92

    var body: some View {
        Image(systemName: "point.3.connected.trianglepath.dotted")
            .font(.system(size: size * 0.55, weight: .light))
            .foregroundStyle(.white.opacity(opacity))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
