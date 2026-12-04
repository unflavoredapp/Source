import Foundation

/// Hand-rolled FairPlay decrypt profile per Store device family.
/// Acquisition already pins family-correct IPAs; this tunes the on-device mremap path.
enum DeviceFamilyFairPlay {
    struct Profile: Sendable {
        let family: DeviceFamily
        /// Pass to `fp_decrypt_tree_ex` / `fp_count_targets_ex`.
        let treeFlags: Int32
        /// Whether nested Watch companions should be skipped (phone/pad only).
        let skipNestedWatch: Bool
        /// Best-effort note shown in the decrypt console.
        let consoleNote: String
        /// If false, refuse FairPlay and point at the family-correct path (Mac unwrap).
        let supportsMremap: Bool
    }

    static func profile(for family: DeviceFamily) -> Profile {
        switch family {
        case .phone, .pad:
            return Profile(
                family: family,
                treeFlags: Int32(FP_TREE_SKIP_WATCH),
                skipNestedWatch: true,
                consoleNote: "FairPlay profile: \(family.displayName) (skip nested Watch)",
                supportsMremap: true
            )
        case .tv:
            return Profile(
                family: family,
                treeFlags: 0,
                skipNestedWatch: false,
                consoleNote: "FairPlay profile: tvOS — page-aligned mremap + native cryptid",
                supportsMremap: true
            )
        case .watch:
            return Profile(
                family: family,
                // Pure watch packages live under Payload/*.app — do not skip Watch/.
                treeFlags: 0,
                skipNestedWatch: false,
                consoleNote: "FairPlay profile: watchOS — ARM64_32 slices + page-aligned mremap",
                supportsMremap: true
            )
        case .vision:
            return Profile(
                family: family,
                treeFlags: 0,
                skipNestedWatch: false,
                consoleNote: "FairPlay profile: visionOS — page-aligned mremap + native cryptid",
                supportsMremap: true
            )
        case .mac:
            return Profile(
                family: family,
                treeFlags: Int32(FP_TREE_SKIP_WATCH),
                skipNestedWatch: true,
                consoleNote: "Mac packages use hand-rolled StoreAgent unwrap (dpInfo) — not FairPlay mremap",
                supportsMremap: false
            )
        }
    }
}
