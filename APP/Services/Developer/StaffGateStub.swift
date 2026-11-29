import Foundation

@MainActor
final class StaffGate: ObservableObject {
    static let shared = StaffGate()
    var mdid: String { "" }
}
