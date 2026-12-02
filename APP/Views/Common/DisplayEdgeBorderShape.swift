import SwiftUI
import UIKit

/// Continuous display-edge path that hugs rounded corners and wraps a notch / Dynamic Island cutout.
struct DisplayEdgeBorderShape: Shape {
    var cutout: DeviceDisplayCutout
    /// Extra inset from the view bounds (matches EdgeIndicatorConfig.cornerInset).
    var inset: CGFloat = 1.5

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 40, r.height > 80 else {
            return Path(roundedRect: r, cornerRadius: 20, style: .continuous)
        }

        switch cutout {
        case .notch:
            return notchedPath(in: r)
        case .dynamicIsland:
            return islandPath(in: r)
        case .none:
            let corner = min(r.width, r.height) * 0.12
            return Path(roundedRect: r, cornerRadius: corner, style: .continuous)
        }
    }

    // MARK: - Notch (iPhone 13–style)

    private func notchedPath(in r: CGRect) -> Path {
        // Proportions tuned to the classic sensor housing (iPhone 13 family).
        let corner = min(r.width, r.height) * 0.118
        let notchWidth = min(r.width * 0.54, 210)
        let notchDepth = min(max(ScreenSafeArea.top * 0.72, 28), 36)
        let notchRadius: CGFloat = 8
        let shoulder: CGFloat = 7
        let notchLeft = r.midX - notchWidth / 2
        let notchRight = r.midX + notchWidth / 2
        let notchBottom = r.minY + notchDepth

        var path = Path()
        // Top-left outer corner → start of left notch shoulder.
        path.move(to: CGPoint(x: r.minX + corner, y: r.minY))
        path.addLine(to: CGPoint(x: notchLeft - shoulder, y: r.minY))

        // Drop into the notch (left shoulder).
        path.addQuadCurve(
            to: CGPoint(x: notchLeft, y: r.minY + shoulder),
            control: CGPoint(x: notchLeft, y: r.minY)
        )
        path.addLine(to: CGPoint(x: notchLeft, y: notchBottom - notchRadius))
        path.addQuadCurve(
            to: CGPoint(x: notchLeft + notchRadius, y: notchBottom),
            control: CGPoint(x: notchLeft, y: notchBottom)
        )
        path.addLine(to: CGPoint(x: notchRight - notchRadius, y: notchBottom))
        path.addQuadCurve(
            to: CGPoint(x: notchRight, y: notchBottom - notchRadius),
            control: CGPoint(x: notchRight, y: notchBottom)
        )
        path.addLine(to: CGPoint(x: notchRight, y: r.minY + shoulder))
        path.addQuadCurve(
            to: CGPoint(x: notchRight + shoulder, y: r.minY),
            control: CGPoint(x: notchRight, y: r.minY)
        )

        // Top-right → clockwise around the display.
        path.addLine(to: CGPoint(x: r.maxX - corner, y: r.minY))
        path.addQuadCurve(
            to: CGPoint(x: r.maxX, y: r.minY + corner),
            control: CGPoint(x: r.maxX, y: r.minY)
        )
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - corner))
        path.addQuadCurve(
            to: CGPoint(x: r.maxX - corner, y: r.maxY),
            control: CGPoint(x: r.maxX, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: r.minX + corner, y: r.maxY))
        path.addQuadCurve(
            to: CGPoint(x: r.minX, y: r.maxY - corner),
            control: CGPoint(x: r.minX, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + corner))
        path.addQuadCurve(
            to: CGPoint(x: r.minX + corner, y: r.minY),
            control: CGPoint(x: r.minX, y: r.minY)
        )
        path.closeSubpath()
        return path
    }

    // MARK: - Dynamic Island

    private func islandPath(in r: CGRect) -> Path {
        let corner = min(r.width, r.height) * 0.118
        let islandWidth = min(r.width * 0.34, 140)
        let islandHeight: CGFloat = 18
        let islandTop = r.minY + 11
        let islandLeft = r.midX - islandWidth / 2
        let islandRight = r.midX + islandWidth / 2
        let islandBottom = islandTop + islandHeight
        let capsuleRadius = islandHeight / 2

        var path = Path()
        path.move(to: CGPoint(x: r.minX + corner, y: r.minY))
        path.addLine(to: CGPoint(x: islandLeft - 4, y: r.minY))
        path.addQuadCurve(
            to: CGPoint(x: islandLeft, y: islandTop),
            control: CGPoint(x: islandLeft, y: r.minY)
        )
        // Capsule cutout around the island.
        path.addArc(
            center: CGPoint(x: islandLeft + capsuleRadius, y: islandTop + capsuleRadius),
            radius: capsuleRadius,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: islandRight - capsuleRadius, y: islandBottom))
        path.addArc(
            center: CGPoint(x: islandRight - capsuleRadius, y: islandTop + capsuleRadius),
            radius: capsuleRadius,
            startAngle: .degrees(90),
            endAngle: .degrees(-90),
            clockwise: false
        )
        path.addQuadCurve(
            to: CGPoint(x: islandRight + 4, y: r.minY),
            control: CGPoint(x: islandRight, y: r.minY)
        )
        path.addLine(to: CGPoint(x: r.maxX - corner, y: r.minY))
        path.addQuadCurve(
            to: CGPoint(x: r.maxX, y: r.minY + corner),
            control: CGPoint(x: r.maxX, y: r.minY)
        )
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - corner))
        path.addQuadCurve(
            to: CGPoint(x: r.maxX - corner, y: r.maxY),
            control: CGPoint(x: r.maxX, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: r.minX + corner, y: r.maxY))
        path.addQuadCurve(
            to: CGPoint(x: r.minX, y: r.maxY - corner),
            control: CGPoint(x: r.minX, y: r.maxY)
        )
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + corner))
        path.addQuadCurve(
            to: CGPoint(x: r.minX + corner, y: r.minY),
            control: CGPoint(x: r.minX, y: r.minY)
        )
        path.closeSubpath()
        return path
    }
}
