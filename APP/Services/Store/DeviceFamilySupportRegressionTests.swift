import Foundation

/// In-app regression checks for the pure device-family helpers.
/// Callable from DEBUG tooling; mirrored by `APPTests/DeviceFamilySupportTests.swift` for XCTest.
enum DeviceFamilySupportRegressionTests {
    /// Returns human-readable failure messages (empty = all passed).
    static func run() -> [String] {
        var failures: [String] = []
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { failures.append(message) }
        }

        expect(DeviceFamily.phone.persistenceToken == "phone", "phone token")
        expect(DeviceFamily.tv.displayName == "Apple TV", "tv display name")
        expect(DeviceFamily.mac.osName == "macOS", "mac os name")
        expect(DeviceFamily.vision.formattedMinimumOS("2.0") == "visionOS 2.0", "vision requires label")
        expect(DeviceFamily.pad.storefrontBadge == "IPAD", "pad storefront badge")
        expect(DeviceFamily.selectableCases == [.phone, .pad, .tv], "selectable picker families")
        expect(DeviceFamily.phone.isSelectable, "phone selectable")
        expect(!DeviceFamily.mac.isSelectable, "mac retired from picker")
        expect(!DeviceFamily.watch.isSelectable, "watch retired from picker")
        expect(!DeviceFamily.vision.isSelectable, "vision retired from picker")
        expect(DeviceFamily.mac.coalescedForSelection() == .phone, "retired mac → phone")
        expect(DeviceFamily.tv.allowsUnpinnedCatalogMiss, "tv allows unpinned catalog miss (ipatool)")
        expect(!DeviceFamily.watch.allowsUnpinnedCatalogMiss, "watch still requires evid pin")
        expect(DeviceFamily.watch.storePlatformCatalogs.first == "enterprisestore", "watch MDM catalog")
        expect(DeviceFamily.tv.storePlatformCatalogs == ["atv9"], "tv MDM catalog")
        expect(DeviceFamily.decode("Apple Watch") == .watch, "legacy watch decode")
        expect(DeviceFamily.decode("vision") == .vision, "vision token decode")
        expect(DeviceFamily.decode("toaster") == nil, "unknown decode fails closed")
        expect(DeviceFamily.decodePersisted(nil) == .phone, "missing persisted → phone")
        expect(DeviceFamily.decodePersisted("nope") == nil, "unknown persisted fails closed")

        let watchPaths = PackagePlatformValidation.infoPlistCandidatePaths(
            filenames: [
                "Payload/Host.app/Info.plist",
                "Payload/Host.app/Watch/WatchApp.app/Info.plist"
            ],
            expected: "WatchOS"
        )
        expect(watchPaths.first == "Payload/Host.app/Watch/WatchApp.app/Info.plist", "watch nested first")

        let tvPaths = PackagePlatformValidation.infoPlistCandidatePaths(
            filenames: [
                "Payload/Host.app/Info.plist",
                "Payload/Host.app/Watch/WatchApp.app/Info.plist"
            ],
            expected: "AppleTVOS"
        )
        expect(tvPaths == ["Payload/Host.app/Info.plist"], "tv excludes nested watch")

        let watchOK = PackagePlatformValidation.evaluate(
            platformsByPath: [
                "Payload/Host.app/Info.plist": ["iPhoneOS"],
                "Payload/Host.app/Watch/W.app/Info.plist": ["WatchOS"]
            ],
            candidatePaths: PackagePlatformValidation.infoPlistCandidatePaths(
                filenames: [
                    "Payload/Host.app/Info.plist",
                    "Payload/Host.app/Watch/W.app/Info.plist"
                ],
                expected: "WatchOS"
            ),
            expected: "WatchOS"
        )
        expect(watchOK == .valid, "watch nested platforms validate")

        expect((try? ProductPageEvidSelection.select(["9"], platform: "mac")) == "9", "single evid")
        expect((try? ProductPageEvidSelection.select(["1", "2"], platform: "mac")) == nil, "ambiguous evid throws")
        expect((try? ProductPageEvidSelection.select([], platform: "mac")) == nil, "empty evid throws")

        expect(
            StoreAssetPlatformGate.rejectionReason(family: .mac, metadata: nil, hasDPInfo: false) != nil,
            "mac requires dpInfo"
        )
        expect(
            StoreAssetPlatformGate.rejectionReason(
                family: .mac,
                metadata: ["software-platform": "iOS"],
                hasDPInfo: true
            ) != nil,
            "mac rejects ios asset"
        )
        expect(
            StoreAssetPlatformGate.rejectionReason(
                family: .tv,
                metadata: ["softwarePlatform": "iphoneos"],
                hasDPInfo: false
            ) != nil,
            "tv rejects ios asset"
        )

        expect(TrackIdentifier.numericIfAlreadyResolved("42") == "42", "numeric track id")
        expect(TrackIdentifier.numericIfAlreadyResolved("com.app") == nil, "bundle is not numeric")

        expect(
            DeviceFamily.tv.allowsSearchHit(
                stubResult(devices: ["iPhone14,2"]),
                source: .curatedOrLegacy
            ) == false,
            "legacy ios hit blocked for tv"
        )
        expect(
            DeviceFamily.tv.allowsSearchHit(
                stubResult(devices: ["AppleTV6,2"]),
                source: .curatedOrLegacy
            ) == true,
            "legacy tv hit allowed"
        )

        return failures
    }

    private static func stubResult(devices: [String]?) -> iTunesSearchResult {
        iTunesSearchResult(
            trackId: 1,
            trackName: "Stub",
            artistName: nil,
            bundleId: "com.example.stub",
            version: "1.0",
            formattedPrice: nil,
            price: 0,
            currency: nil,
            trackViewUrl: "https://apps.apple.com",
            artworkUrl60: nil,
            artworkUrl100: nil,
            artworkUrl512: nil,
            screenshotUrls: nil,
            ipadScreenshotUrls: nil,
            description: nil,
            releaseNotes: nil,
            sellerName: nil,
            genres: nil,
            primaryGenreName: nil,
            contentAdvisoryRating: nil,
            averageUserRating: nil,
            userRatingCount: nil,
            fileSizeBytes: nil,
            minimumOsVersion: nil,
            currentVersionReleaseDate: nil,
            releaseDate: nil,
            isGameCenterEnabled: nil,
            supportedDevices: devices,
            languageCodesISO2A: nil,
            advisories: nil,
            features: nil
        )
    }
}
