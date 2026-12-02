import Foundation

@MainActor
class PurchaseManager: @unchecked Sendable {
    static let shared = PurchaseManager()

    private let searchManager = SearchManager.shared
    private init() {}

    func checkAppOwnership(
        appIdentifier: String,
        account: Account,
        countryCode: String = "",
        isFree: Bool = false,
        deviceFamily: DeviceFamily = .phone
    ) async -> Result<Bool, PurchaseError> {
        let result = await checkAppOwnershipDetailed(
            appIdentifier: appIdentifier,
            account: account,
            countryCode: countryCode,
            isFree: isFree,
            deviceFamily: deviceFamily
        )
        return result.map { $0.owned }
    }

    /// Ownership check that resolves bundle IDs → numeric track IDs once (device-family aware)
    /// and preserves the raw Store `songList` for the download manager / dpInfo path.
    func checkAppOwnershipDetailed(
        appIdentifier: String,
        account: Account,
        countryCode: String = "",
        isFree: Bool = false,
        deviceFamily: DeviceFamily = .phone
    ) async -> Result<(trackId: String, owned: Bool, songList: [[String: Any]]?), PurchaseError> {
        let trackId: String
        do {
            trackId = try await resolveTrackId(
                appIdentifier: appIdentifier,
                countryCode: countryCode,
                deviceFamily: deviceFamily
            )
        } catch {
            return .failure(mapLookupError(error))
        }

        do {
            let downloadResult = try await StoreRequest.shared.downloadWithRawSongList(
                appIdentifier: trackId,
                account: account,
                deviceFamily: deviceFamily
            )
            let owned = !downloadResult.response.songList.isEmpty
            return .success((
                trackId: trackId,
                owned: owned,
                songList: owned ? downloadResult.rawSongList : nil
            ))
        } catch let storeError as StoreError {
            switch storeError {
            case .licenseExpired:
                // Expired license → redownload / download again, keep raw songList for prefetch.
                do {
                    let renewed = try await StoreRequest.shared.downloadWithRawSongList(
                        appIdentifier: trackId,
                        account: account,
                        deviceFamily: deviceFamily
                    )
                    let owned = !renewed.response.songList.isEmpty
                    return .success((
                        trackId: trackId,
                        owned: owned,
                        songList: owned ? renewed.rawSongList : nil
                    ))
                } catch {
                    return handleOwnershipError(error, isFree: isFree).map {
                        (trackId: trackId, owned: $0, songList: nil)
                    }
                }
            case .notOwned, .invalidLicense:
                return handleOwnershipError(storeError, isFree: isFree).map {
                    (trackId: trackId, owned: $0, songList: nil)
                }
            default:
                return handleOwnershipError(storeError, isFree: isFree).map {
                    (trackId: trackId, owned: $0, songList: nil)
                }
            }
        } catch {
            return handleOwnershipError(error, isFree: isFree).map {
                (trackId: trackId, owned: $0, songList: nil)
            }
        }
    }

    /// Resolve a bundle id or numeric adam id into the Store track id for this device family.
    private func resolveTrackId(
        appIdentifier: String,
        countryCode: String,
        deviceFamily: DeviceFamily = .phone
    ) async throws -> String {
        let trimmed = appIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SearchError.missingIdentifier
        }
        if let numeric = TrackIdentifier.numericIfAlreadyResolved(trimmed) {
            return numeric
        }
        let trackIdResult = await searchManager.getTrackId(
            bundleIdentifier: trimmed,
            countryCode: countryCode,
            deviceFamily: deviceFamily
        )
        switch trackIdResult {
        case .success(let id):
            return String(id)
        case .failure(let error):
            throw error
        }
    }

    /// Keep lookup failures in their real category — don't collapse network/rate-limit into appNotFound.
    private func mapLookupError(_ error: Error) -> PurchaseError {
        if let searchError = error as? SearchError {
            switch searchError {
            case .appNotFound, .noResults:
                return .appNotFound(searchError.localizedDescription)
            case .networkError(let underlying):
                return .networkError(underlying)
            case .rateLimited:
                return .networkError(searchError)
            case .invalidBundleId, .invalidTrackId, .invalidAppIdentifier, .missingIdentifier, .emptyQuery, .invalidLimit:
                return .invalidIdentifier(searchError.localizedDescription)
            case .deviceFamilyUnavailable:
                return .appNotFound(searchError.localizedDescription)
            case .invalidResponse:
                return .networkError(searchError)
            }
        }
        if let purchaseError = error as? PurchaseError {
            return purchaseError
        }
        return .networkError(error)
    }

    private func handleOwnershipError(_ error: Error, isFree: Bool) -> Result<Bool, PurchaseError> {
        if let storeError = error as? StoreError {
            switch storeError {
            case .invalidLicense, .notOwned:
                return .success(false)
            case .codeRequired:
                return .failure(.passwordTokenExpired("dl_err_itunes_session_2fa".localized))
            case .authenticationFailed, .userInteractionRequired, .paymentVerificationRequired, .lockedAccount, .invalidCredentials:
                if isFree {
                    // Not verified ownership — caller must treat as "unowned / try purchase", not licensed.
                    return .success(false)
                }
                return .failure(.passwordTokenExpired(storeError.localizedDescription))
            case .appNotAvailableInStorefront:
                return .failure(.licenseCheckFailed("purchase_err_region_unavailable".localized))
            case .tooManyRequests:
                return .failure(.networkError(storeError))
            default:
                return .failure(.networkError(storeError))
            }
        }
        return .failure(.networkError(error))
    }

    func purchaseAppIfNeeded(
        appIdentifier: String,
        account: Account,
        countryCode: String = "",
        isFree: Bool = false,
        deviceFamily: DeviceFamily = .phone
    ) async -> Result<PurchaseResult, PurchaseError> {
        // Resolve once — every Store call and PurchaseResult carries the numeric track id.
        let trackId: String
        do {
            trackId = try await resolveTrackId(
                appIdentifier: appIdentifier,
                countryCode: countryCode,
                deviceFamily: deviceFamily
            )
        } catch {
            return .failure(mapLookupError(error))
        }

        if isFree {
            let purchaseRes = await performPurchase(
                trackId: trackId,
                account: account,
                deviceFamily: deviceFamily
            )
            if case .success = purchaseRes {
                return purchaseRes
            }
            let ownershipFallback = await checkAppOwnershipDetailed(
                appIdentifier: trackId,
                account: account,
                countryCode: countryCode,
                isFree: true,
                deviceFamily: deviceFamily
            )
            switch ownershipFallback {
            case .success(let fallback):
                if fallback.owned {
                    return .success(PurchaseResult(
                        trackId: fallback.trackId,
                        success: true,
                        message: "purchase_ok_existing_license".localized,
                        licenseInfo: nil,
                        downloadSongList: fallback.songList,
                        licenseVerified: true
                    ))
                }
                if case .failure(let pe) = purchaseRes {
                    switch pe {
                    case .passwordTokenExpired:
                        return purchaseRes
                    case .paymentRequired, .licenseCheckFailed, .networkError, .unknownError:
                        // Skipped purchase ≠ verified license. Downstream must not treat this as owned.
                        return .success(PurchaseResult(
                            trackId: trackId,
                            success: true,
                            message: "purchase_skip_free_purchase".localized,
                            licenseInfo: nil,
                            downloadSongList: nil,
                            licenseVerified: false
                        ))
                    default:
                        return purchaseRes
                    }
                }
                return purchaseRes
            case .failure(let pe):
                switch pe {
                case .passwordTokenExpired:
                    return .failure(pe)
                case .paymentRequired, .licenseCheckFailed, .networkError, .unknownError:
                    return .success(PurchaseResult(
                        trackId: trackId,
                        success: true,
                        message: "purchase_skip_free_ownership".localized,
                        licenseInfo: nil,
                        downloadSongList: nil,
                        licenseVerified: false
                    ))
                default:
                    if case .failure = purchaseRes {
                        return purchaseRes
                    }
                    return .failure(pe)
                }
            }
        }

        let ownershipResult = await checkAppOwnershipDetailed(
            appIdentifier: trackId,
            account: account,
            countryCode: countryCode,
            isFree: false,
            deviceFamily: deviceFamily
        )
        switch ownershipResult {
        case .success(let ownership):
            if ownership.owned {
                return .success(PurchaseResult(
                    trackId: ownership.trackId,
                    success: true,
                    message: "purchase_ok_already_owned".localized,
                    licenseInfo: nil,
                    downloadSongList: ownership.songList,
                    licenseVerified: true
                ))
            }
            return await performPurchase(
                trackId: ownership.trackId,
                account: account,
                deviceFamily: deviceFamily
            )
        case .failure(let error):
            return .failure(error)
        }
    }

    private func performPurchase(
        trackId: String,
        account: Account,
        deviceFamily: DeviceFamily = .phone
    ) async -> Result<PurchaseResult, PurchaseError> {
        do {
            let _ = try await StoreRequest.shared.purchase(
                appIdentifier: trackId,
                account: account,
                deviceFamily: deviceFamily
            )
            return .success(PurchaseResult(
                trackId: trackId,
                success: true,
                message: "purchase_ok_zero_price".localized,
                licenseInfo: nil,
                downloadSongList: nil,
                licenseVerified: true
            ))
        } catch let storeError as StoreError {
            switch storeError {
            case .authenticationFailed, .invalidCredentials:
                if let refreshed = await attemptRefreshToken(account: account) {
                    do {
                        let _ = try await StoreRequest.shared.purchase(
                            appIdentifier: trackId,
                            account: refreshed,
                            deviceFamily: deviceFamily
                        )
                        NotificationCenter.default.post(name: .accountStoreTokensRefreshed, object: refreshed)
                        return .success(PurchaseResult(
                            trackId: trackId,
                            success: true,
                            message: "purchase_ok_token_refreshed".localized,
                            licenseInfo: nil,
                            downloadSongList: nil,
                            licenseVerified: true
                        ))
                    } catch {
                        return await handlePurchaseError(
                            error as? StoreError ?? .unknownError,
                            trackId: trackId,
                            account: refreshed,
                            deviceFamily: deviceFamily
                        )
                    }
                }
            default:
                break
            }
            return await handlePurchaseError(
                storeError,
                trackId: trackId,
                account: account,
                deviceFamily: deviceFamily
            )
        } catch {
            return .failure(.networkError(error))
        }
    }

    private func attemptRefreshToken(account: Account) async -> Account? {
        // Prefer silent password reauth (no second 2FA on a trusted device).
        if let fresh = try? await AppStore.this.ensureFreshStoreSession(force: true) {
            return fresh
        }
        if let pwd = StoreRequest.shared.storedPassword(for: account.email), !pwd.isEmpty,
           let fresh = try? await AuthenticationManager.shared.reauthenticate(email: account.email, password: pwd) {
            await MainActor.run {
                AppStore.this.updateAccount(fresh)
                if AppStore.this.selectedAccount?.email == fresh.email {
                    AppStore.this.selectedAccount = fresh
                }
            }
            return fresh
        }
        let refreshed = AuthenticationManager.shared.refreshCookies(for: account)
        let isValid = await AuthenticationManager.shared.validateAccount(refreshed)
        return isValid ? refreshed : nil
    }

    private func handlePurchaseError(
        _ error: StoreError,
        trackId: String,
        account: Account,
        deviceFamily: DeviceFamily = .phone
    ) async -> Result<PurchaseResult, PurchaseError> {
        switch error {
        case .licenseExpired, .invalidLicense:
            do {
                let renewed = try await StoreRequest.shared.downloadWithRawSongList(
                    appIdentifier: trackId,
                    account: account,
                    deviceFamily: deviceFamily
                )
                if !renewed.response.songList.isEmpty {
                    return .success(PurchaseResult(
                        trackId: trackId,
                        success: true,
                        message: "purchase_ok_redownload".localized,
                        licenseInfo: nil,
                        downloadSongList: renewed.rawSongList,
                        licenseVerified: true
                    ))
                }
                return .failure(.licenseCheckFailed("purchase_err_no_license".localized))
            } catch {
                return .failure(.networkError(error))
            }
        case .codeRequired:
            return .failure(.passwordTokenExpired("dl_err_itunes_session_2fa".localized))
        case .authenticationFailed, .invalidCredentials:
            let detail = "purchase_err_itunes_session_expired".localized(error.localizedDescription)
            return .failure(.passwordTokenExpired(detail))
        case .userInteractionRequired:
            return .failure(.paymentRequired("purchase_err_identity_verification".localized))
        case .paymentVerificationRequired:
            return .failure(.paymentRequired("purchase_err_payment_verification".localized))
        case .termsOfServiceUpdateRequired:
            return .failure(.licenseCheckFailed("purchase_err_terms".localized))
        case .ageVerificationRequired:
            return .failure(.licenseCheckFailed("purchase_err_age_verification".localized))
        case .storefrontChangeRequired, .appNotAvailableInStorefront:
            return .failure(.invalidCountry("purchase_err_region_unavailable".localized))
        case .tooManyRequests:
            return .failure(.networkError(error))
        case .lockedAccount:
            return .failure(.licenseCheckFailed("purchase_err_account_locked".localized))
        default:
            return .failure(.unknownError(error.localizedDescription))
        }
    }

}

struct PurchaseResult {
    let trackId: String
    let success: Bool
    let message: String
    let licenseInfo: LicenseInfo?
    var downloadSongList: [[String: Any]]? = nil
    /// `true` when Store confirmed ownership or a purchase completed.
    /// `false` for free-app skip paths where purchase/ownership was bypassed — not a verified license.
    var licenseVerified: Bool = true
}

struct LicenseInfo {
    let licenseId: String
    let purchaseDate: Date
    let expirationDate: Date?
    let isValid: Bool
}

enum PurchaseError: LocalizedError {
    case invalidIdentifier(String)
    case appNotFound(String)
    case priceMismatch(String)
    case invalidCountry(String)
    case passwordTokenExpired(String)
    case licenseAlreadyExists(String)
    case paymentRequired(String)
    case licenseCheckFailed(String)
    case networkError(Error)
    case unknownError(String)
    var errorDescription: String? {
        switch self {
        case .invalidIdentifier(let message):
            return "purchase_err_invalid_app_id".localized(message)
        case .appNotFound(let message):
            return "dl_err_app_not_found".localized(message)
        case .priceMismatch(let message):
            return "purchase_err_price_mismatch".localized(message)
        case .invalidCountry(let message):
            return "purchase_err_invalid_country".localized(message)
        case .passwordTokenExpired(let message):
            return "purchase_err_session_expired".localized(message)
        case .licenseAlreadyExists(let message):
            return "purchase_err_license_exists".localized(message)
        case .paymentRequired(let message):
            return "purchase_err_payment_required".localized(message)
        case .licenseCheckFailed(let message):
            return "dl_err_license_check".localized(message)
        case .networkError(let error):
            return "dl_err_network".localized(error.localizedDescription)
        case .unknownError(let message):
            return "dl_err_unknown_detail".localized(message)
        }
    }
}
