import XCTest
@testable import UNlicense

/// Pure-logic coverage for device-family persistence, platform validation,
/// product-page evid selection, asset gating, and track-id helpers.
final class DeviceFamilySupportTests: XCTestCase {

    // MARK: - Persistence tokens

    func testPersistenceTokensAreStable() {
        XCTAssertEqual(DeviceFamily.phone.persistenceToken, "phone")
        XCTAssertEqual(DeviceFamily.tv.persistenceToken, "tv")
        XCTAssertEqual(DeviceFamily.watch.displayName, "Apple Watch")
        XCTAssertEqual(DeviceFamily.vision.displayName, "Vision")
    }

    func testStorefrontMetadataLabels() {
        XCTAssertEqual(DeviceFamily.mac.osName, "macOS")
        XCTAssertEqual(DeviceFamily.pad.storefrontBadge, "IPAD")
        XCTAssertEqual(DeviceFamily.vision.formattedMinimumOS("2.0"), "visionOS 2.0")
        XCTAssertNil(DeviceFamily.phone.formattedMinimumOS(nil))
        XCTAssertNil(DeviceFamily.phone.formattedMinimumOS(""))
    }

    func testHandRolledFairPlayProfiles() {
        let phone = DeviceFamilyFairPlay.profile(for: .phone)
        XCTAssertTrue(phone.supportsMremap)
        XCTAssertTrue(phone.skipNestedWatch)
        XCTAssertNotEqual(phone.treeFlags, 0)

        let watch = DeviceFamilyFairPlay.profile(for: .watch)
        XCTAssertTrue(watch.supportsMremap)
        XCTAssertFalse(watch.skipNestedWatch)
        XCTAssertEqual(watch.treeFlags, 0)

        let tv = DeviceFamilyFairPlay.profile(for: .tv)
        XCTAssertEqual(tv.treeFlags, 0)
        XCTAssertTrue(tv.supportsMremap)

        let mac = DeviceFamilyFairPlay.profile(for: .mac)
        XCTAssertFalse(mac.supportsMremap)
        XCTAssertTrue(mac.consoleNote.localizedCaseInsensitiveContains("StoreAgent"))
    }

    func testMacPackageDecryptorRouting() {
        let pkg = URL(fileURLWithPath: "/tmp/Game.pkg")
        XCTAssertTrue(MacPackageDecryptor.looksLikeMacPackage(pkg))
        XCTAssertTrue(MacPackageDecryptor.shouldUseStoreAgentUnwrap(url: pkg, deviceFamily: .phone))
        XCTAssertTrue(MacPackageDecryptor.shouldUseStoreAgentUnwrap(
            url: URL(fileURLWithPath: "/tmp/Anything.ipa"),
            deviceFamily: .mac
        ))

        let macTitle = URL(fileURLWithPath: "/tmp/Make-A-Zombie-MAC_1.3.ipa")
        XCTAssertTrue(MacPackageDecryptor.looksLikeMacPackage(macTitle))
    }

    /// Cross-check against majd/ipatool `Platform.metadataPlatform` + download pin rules.
    func testIpatoolAcquisitionParityFlags() {
        XCTAssertEqual(DeviceFamily.watch.storePlatformCatalogs.first, "enterprisestore")
        XCTAssertTrue(DeviceFamily.watch.storePlatformCatalogs.contains("iphone"))
        XCTAssertEqual(DeviceFamily.tv.storePlatformCatalogs, ["atv9"])
        XCTAssertEqual(DeviceFamily.vision.storePlatformCatalogs, ["realityDevice"])
        XCTAssertTrue(DeviceFamily.mac.storePlatformCatalogs.isEmpty)

        XCTAssertTrue(DeviceFamily.tv.allowsUnpinnedCatalogMiss)
        XCTAssertFalse(DeviceFamily.watch.allowsUnpinnedCatalogMiss)
        XCTAssertFalse(DeviceFamily.vision.allowsUnpinnedCatalogMiss)
        XCTAssertFalse(DeviceFamily.mac.allowsUnpinnedCatalogMiss)

        XCTAssertTrue(DeviceFamily.tv.requiresPlatformVersionPin)
        XCTAssertTrue(DeviceFamily.watch.supportsOnDeviceFairPlayDecrypt)
        XCTAssertFalse(DeviceFamily.mac.supportsOnDeviceFairPlayDecrypt)
        XCTAssertTrue(DeviceFamily.mac.supportsOnDeviceDecrypt)
    }

    func testDecodeAcceptsTokensAndLegacyDisplayNames() {
        XCTAssertEqual(DeviceFamily.decode("tv"), .tv)
        XCTAssertEqual(DeviceFamily.decode("Apple TV"), .tv)
        XCTAssertEqual(DeviceFamily.decode("Apple Watch"), .watch)
        XCTAssertEqual(DeviceFamily.decode("Vision"), .vision)
        XCTAssertEqual(DeviceFamily.decode("Mac"), .mac)
        XCTAssertNil(DeviceFamily.decode("toaster"))
        XCTAssertNil(DeviceFamily.decode(""))
        XCTAssertNil(DeviceFamily.decode(nil))
    }

    func testDecodePersistedFailsClosedOnUnknown() {
        XCTAssertEqual(DeviceFamily.decodePersisted(nil), .phone)
        XCTAssertEqual(DeviceFamily.decodePersisted(""), .phone)
        XCTAssertEqual(DeviceFamily.decodePersisted("pad"), .pad)
        XCTAssertNil(DeviceFamily.decodePersisted("not-a-family"))
    }

    // MARK: - Watch / host Info.plist selection

    func testWatchCandidatesPreferNestedWatchApp() {
        let filenames = [
            "Payload/Host.app/Info.plist",
            "Payload/Host.app/Watch/WatchApp.app/Info.plist",
            "Payload/Host.app/PlugIns/Foo.appex/Info.plist"
        ]
        let paths = PackagePlatformValidation.infoPlistCandidatePaths(
            filenames: filenames,
            expected: "WatchOS"
        )
        XCTAssertEqual(paths.first, "Payload/Host.app/Watch/WatchApp.app/Info.plist")
        XCTAssertTrue(paths.contains("Payload/Host.app/Info.plist"))
        XCTAssertFalse(paths.contains(where: { $0.contains(".appex/") }))
    }

    func testNonWatchCandidatesExcludeEmbeddedWatch() {
        let filenames = [
            "Payload/Host.app/Info.plist",
            "Payload/Host.app/Watch/WatchApp.app/Info.plist"
        ]
        let paths = PackagePlatformValidation.infoPlistCandidatePaths(
            filenames: filenames,
            expected: "AppleTVOS"
        )
        XCTAssertEqual(paths, ["Payload/Host.app/Info.plist"])
    }

    func testPlatformEvaluateValidMismatchImpossible() {
        let candidates = ["Payload/App.app/Info.plist"]
        let valid = PackagePlatformValidation.evaluate(
            platformsByPath: ["Payload/App.app/Info.plist": ["AppleTVOS"]],
            candidatePaths: candidates,
            expected: "AppleTVOS"
        )
        XCTAssertEqual(valid, .valid)

        let mismatch = PackagePlatformValidation.evaluate(
            platformsByPath: ["Payload/App.app/Info.plist": ["iPhoneOS"]],
            candidatePaths: candidates,
            expected: "WatchOS"
        )
        if case .mismatch = mismatch {
            // expected
        } else {
            XCTFail("expected mismatch, got \(mismatch)")
        }

        let impossible = PackagePlatformValidation.evaluate(
            platformsByPath: [:],
            candidatePaths: candidates,
            expected: "XROS"
        )
        if case .impossible = impossible {
            // expected
        } else {
            XCTFail("expected impossible, got \(impossible)")
        }
    }

    func testWatchNestedPlatformWinsOverHostIOS() {
        let candidates = PackagePlatformValidation.infoPlistCandidatePaths(
            filenames: [
                "Payload/Host.app/Info.plist",
                "Payload/Host.app/Watch/W.app/Info.plist"
            ],
            expected: "WatchOS"
        )
        let outcome = PackagePlatformValidation.evaluate(
            platformsByPath: [
                "Payload/Host.app/Info.plist": ["iPhoneOS"],
                "Payload/Host.app/Watch/W.app/Info.plist": ["WatchOS"]
            ],
            candidatePaths: candidates,
            expected: "WatchOS"
        )
        XCTAssertEqual(outcome, .valid)
    }

    // MARK: - Product page evid

    func testProductPageEvidSelection() throws {
        XCTAssertEqual(try ProductPageEvidSelection.select(["42"], platform: "mac"), "42")
        XCTAssertThrowsError(try ProductPageEvidSelection.select([], platform: "mac")) { error in
            XCTAssertEqual(error as? ProductPageEvidSelection.SelectionError, .notFound("mac"))
        }
        XCTAssertThrowsError(try ProductPageEvidSelection.select(["1", "2"], platform: "vision")) { error in
            XCTAssertEqual(error as? ProductPageEvidSelection.SelectionError, .ambiguous("vision", 2))
        }
    }

    // MARK: - Asset gate

    func testMacAssetGateRequiresDPInfoAndRejectsIOS() {
        XCTAssertNotNil(
            StoreAssetPlatformGate.rejectionReason(family: .mac, metadata: nil, hasDPInfo: false)
        )
        XCTAssertNotNil(
            StoreAssetPlatformGate.rejectionReason(
                family: .mac,
                metadata: ["software-platform": "iOS"],
                hasDPInfo: true
            )
        )
        XCTAssertNil(
            StoreAssetPlatformGate.rejectionReason(
                family: .mac,
                metadata: ["software-platform": "osx"],
                hasDPInfo: true
            )
        )
    }

    func testPinnedFamilyRejectsIOSSoftwarePlatform() {
        let reason = StoreAssetPlatformGate.rejectionReason(
            family: .tv,
            metadata: ["softwarePlatform": "iphoneos"],
            hasDPInfo: false
        )
        XCTAssertNotNil(reason)
        XCTAssertNil(
            StoreAssetPlatformGate.rejectionReason(
                family: .phone,
                metadata: ["software-platform": "ios"],
                hasDPInfo: false
            )
        )
    }

    // MARK: - Track id

    func testTrackIdentifierNumericResolution() {
        XCTAssertEqual(TrackIdentifier.numericIfAlreadyResolved("123456"), "123456")
        XCTAssertEqual(TrackIdentifier.numericIfAlreadyResolved(" 99 "), "99")
        XCTAssertNil(TrackIdentifier.numericIfAlreadyResolved("com.example.app"))
        XCTAssertNil(TrackIdentifier.numericIfAlreadyResolved(""))
    }

    // MARK: - Search hygiene

    func testSearchHygieneFiltersLegacyIOSHitsForTV() {
        let iosOnly = iTunesSearchResult(
            trackId: 1,
            trackName: "Phone App",
            artistName: nil,
            bundleId: "com.example.phone",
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
            supportedDevices: ["iPhone14,2"],
            languageCodesISO2A: nil,
            advisories: nil,
            features: nil
        )
        let tvApp = iTunesSearchResult(
            trackId: 2,
            trackName: "TV App",
            artistName: nil,
            bundleId: "com.example.tv",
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
            supportedDevices: ["AppleTV6,2"],
            languageCodesISO2A: nil,
            advisories: nil,
            features: nil
        )
        XCTAssertFalse(DeviceFamily.tv.allowsSearchHit(iosOnly, source: .curatedOrLegacy))
        XCTAssertTrue(DeviceFamily.tv.allowsSearchHit(tvApp, source: .curatedOrLegacy))
        XCTAssertTrue(DeviceFamily.tv.allowsSearchHit(iosOnly, source: .familyCatalog))
        let filtered = DeviceFamily.tv.filterSearchHits([iosOnly, tvApp], source: .curatedOrLegacy)
        XCTAssertEqual(filtered.map(\.trackId), [2])
    }
}
