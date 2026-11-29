import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// AirShare `DocPicker` name → Source `DocumentPicker`.
typealias DocPicker = DocumentPicker

/// AirShare `ShareSheet` name → Source `ActivityView`.
typealias ShareSheet = ActivityView

extension UIActivityViewController {
    /// Present a share sheet for a file URL over the topmost view controller.
    static func share(_ url: URL) {
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        var top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .first
        while let next = top?.presentedViewController { top = next }
        vc.popoverPresentationController?.sourceView = top?.view
        top?.present(vc, animated: true)
    }
}
