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
    /// Optional dylibs/frameworks to seed into SignView (e.g. harvested from a repo IPA).
    @Published var pendingInjections: [SigningInjection] = []
    /// When true, root presents AirShare-style signing sheet over the current tab.
    @Published var presentSheet = false

    func send(
        _ url: URL,
        injections: [SigningInjection] = [],
        presentSheet: Bool = true
    ) {
        pendingIPA = url
        pendingInjections = injections
        self.presentSheet = presentSheet
    }

    func clearSheet() {
        presentSheet = false
        pendingIPA = nil
        pendingInjections = []
    }
}
