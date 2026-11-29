import Foundation

/// A raw byte edit to the app's main Mach-O, resolved from a virtual address.
nonisolated struct BinaryPatch: Sendable, Identifiable, Equatable {
    let id: UUID
    let label: String
    let fileOffset: Int
    let bytes: [UInt8]
    let original: [UInt8]
    init(id: UUID = UUID(), label: String, fileOffset: Int, bytes: [UInt8], original: [UInt8] = []) {
        self.id = id
        self.label = label
        self.fileOffset = fileOffset
        self.bytes = bytes
        self.original = original
    }
}
