import SwiftUI
import UniformTypeIdentifiers

struct StringEditSheet: View {
    let hit: AVXScanHit
    let blue: Color
    let onSave: (BinaryPatch) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(hit: AVXScanHit, blue: Color, onSave: @escaping (BinaryPatch) -> Void) {
        self.hit = hit; self.blue = blue; self.onSave = onSave
        _text = State(initialValue: hit.string)
    }

    private var capacity: Int { hit.string.utf8.count }           // must fit in original byte length
    private var fits: Bool { text.utf8.count <= capacity }
    private var offset: Int { Int(hit.address.replacingOccurrences(of: "0x", with: ""), radix: 16) ?? -1 }

    var body: some View {
        NavigationStack {
            List {
                Section("Original") { Text(hit.string).font(.system(size: 13, design: .monospaced)).foregroundStyle(Theme.subtle) }
                    .listRowBackground(Color(white: 0.08))
                Section("Replacement") {
                    TextField("New string", text: $text, axis: .vertical)
                        .font(.system(size: 14)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text(fits ? "Fits in-place (\(text.utf8.count)/\(capacity) bytes)"
                              : "Too long — must be ≤ \(capacity) bytes (\(text.utf8.count) now)")
                        .font(.caption).foregroundStyle(fits ? .green : .orange)
                }.listRowBackground(Color(white: 0.08))
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle("Edit String").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        // NUL-terminate + pad to the original byte length so surrounding data is preserved.
                        var b = Array(text.utf8)
                        b.append(0)
                        while b.count < capacity + 1 { b.append(0) }
                        let orig = Array(hit.string.utf8) + [0]
                        onSave(BinaryPatch(label: "str \(hit.address): \"\(text.prefix(20))\"", fileOffset: offset, bytes: b, original: orig))
                        dismiss()
                    }.disabled(!fits).foregroundStyle(fits ? blue : Theme.subtle)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
