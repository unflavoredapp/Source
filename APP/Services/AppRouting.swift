import Foundation
import SwiftUI

@MainActor
final class TabRouter: ObservableObject {
    static let shared = TabRouter()

    @Published var requested: TabEnum?

    func select(_ tab: TabEnum) {
        requested = tab
    }
}

@MainActor
final class SigningHandoff: ObservableObject {
    static let shared = SigningHandoff()

    @Published var pendingIPA: URL?
    /// When true, root presents AirShare-style signing sheet over the current tab.
    @Published var presentSheet = false

    func send(_ url: URL, presentSheet: Bool = true) {
        pendingIPA = url
        self.presentSheet = presentSheet
    }

    func clearSheet() {
        presentSheet = false
        pendingIPA = nil
    }
}
