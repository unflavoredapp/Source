import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    var allowsMultipleSelection: Bool = false
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !urls.isEmpty else { return }
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}

/// UIKit presenter for one-off picks (install song, etc.) without embedding a SwiftUI sheet.
@MainActor
enum DocumentPickerPresenter {
    private static var proxy: Proxy?

    static func pickAudio(onPicked: @escaping (URL?) -> Void) {
        present(types: [.audio], multiple: false) { urls in onPicked(urls.first) }
    }

    static func pickFiles(onPicked: @escaping ([URL]) -> Void) {
        present(types: [.item], multiple: true, onPicked: onPicked)
    }

    static func pickFiles(
        types: [UTType],
        multiple: Bool = true,
        onPicked: @escaping ([URL]) -> Void
    ) {
        present(types: types.isEmpty ? [.item] : types, multiple: multiple, onPicked: onPicked)
    }

    private static func present(types: [UTType], multiple: Bool, onPicked: @escaping ([URL]) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = multiple
        let p = Proxy(onPicked: onPicked)
        proxy = p
        picker.delegate = p
        guard let top = topMostViewController() else { onPicked([]); proxy = nil; return }
        top.present(picker, animated: true)
    }

    private static func topMostViewController() -> UIViewController? {
        guard
            let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
            let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
        else { return nil }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    final class Proxy: NSObject, UIDocumentPickerDelegate {
        let onPicked: ([URL]) -> Void
        init(onPicked: @escaping ([URL]) -> Void) { self.onPicked = onPicked }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPicked(urls); DocumentPickerPresenter.proxy = nil
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPicked([]); DocumentPickerPresenter.proxy = nil
        }
    }
}
