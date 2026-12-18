//
// Brand: AirShare
//  BackgroundKeepAlive.swift
//  Keeps AirShare running while a native install is in progress, so you can leave the app mid-install.
//
//  While at least one install workflow is active, a silent audio loop plays (UIBackgroundModes = audio,
//  mixes with whatever else is playing). Optionally posts a quiet progress banner while backgrounded.
//  Nothing runs when no install is active, so idle battery cost is zero.
//

import AVFoundation
import Combine
import CoreLocation
import UIKit
import UserNotifications

@MainActor
final class BackgroundKeepAlive: ObservableObject {
    static let shared = BackgroundKeepAlive()
    static let enabledKey = "APP.keepAlive"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    /// Optional ultra-low-power location pulse while a keep-alive hold is active.
    static let locationKeepAliveKey = "APP.locationKeepAlive"
    static var locationKeepAliveEnabled: Bool {
        UserDefaults.standard.bool(forKey: locationKeepAliveKey)
    }
    /// Persistent service holds (e.g. website decrypt worker) — never idle-teardown these.
    static let webDecryptHoldID = "web-decrypt"
    private static let persistentHoldIDs: Set<String> = [webDecryptHoldID]
    private static let bannerID = "app.install.progress"
    static let songKey = "APP.installSongFile"
    static let songTitleKey = "APP.installSongTitle"

    @Published private(set) var isHolding = false
    @Published private(set) var isPreviewing = false
    @Published private(set) var locationPulseActive = false
    private var songPlayer: AVAudioPlayer?
    private var previewPlayer: AVAudioPlayer?

    private var holds = Set<String>()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var graphBuilt = false
    private var observers: [NSObjectProtocol] = []
    private var ticker: AnyCancellable?
    private var lastPercent = -1
    private var lastBody = ""
    private var idleSince: Date?
    private var resumeAttempts = 0
    private lazy var locationManager: CLLocationManager = {
        let m = CLLocationManager()
        m.delegate = locationDelegate
        m.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        m.distanceFilter = 500
        m.pausesLocationUpdatesAutomatically = true
        m.allowsBackgroundLocationUpdates = true
        m.showsBackgroundLocationIndicator = false
        return m
    }()
    private let locationDelegate = LocationPulseDelegate()

    private init() {}

    // MARK: Install song (optional track instead of silence)

    struct SongError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static var songURL: URL? {
        guard let name = UserDefaults.standard.string(forKey: songKey) else { return nil }
        let u = AppPaths.dir("install-song").appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// Copies the picked file into app storage and remembers it.
    func setSong(from picked: URL) throws {
        let fm = FileManager.default
        let dir = AppPaths.dir("install-song")
        let ext = picked.pathExtension.isEmpty ? "m4a" : picked.pathExtension.lowercased()
        let dest = dir.appendingPathComponent("song-\(UUID().uuidString.prefix(8)).\(ext)")
        try fm.copyItem(at: picked, to: dest)
        guard (try? AVAudioPlayer(contentsOf: dest)) != nil else {
            try? fm.removeItem(at: dest)
            throw SongError(message: "That file can't be played. Try an MP3, M4A, WAV or AAC file.")
        }
        stopPreview()
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where f.lastPathComponent != dest.lastPathComponent {
            try? fm.removeItem(at: f)
        }
        UserDefaults.standard.set(dest.lastPathComponent, forKey: Self.songKey)
        UserDefaults.standard.set(picked.deletingPathExtension().lastPathComponent, forKey: Self.songTitleKey)
    }

    func removeSong() {
        stopPreview()
        let fm = FileManager.default
        let dir = AppPaths.dir("install-song")
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: f)
        }
        UserDefaults.standard.removeObject(forKey: Self.songKey)
        UserDefaults.standard.removeObject(forKey: Self.songTitleKey)
    }

    func togglePreview() {
        if isPreviewing { stopPreview(); return }
        guard !isHolding, let url = Self.songURL, let p = try? AVAudioPlayer(contentsOf: url) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        p.prepareToPlay(); p.play()
        previewPlayer = p
        isPreviewing = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if self?.previewPlayer === p { self?.stopPreview() }
        }
    }

    func stopPreview() {
        guard isPreviewing || previewPlayer != nil else { return }
        previewPlayer?.stop(); previewPlayer = nil; isPreviewing = false
        if !isHolding {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: Hold / release (called with every install workflow)

    func start(_ id: String) {
        guard Self.enabled else { return }
        let first = holds.isEmpty
        holds.insert(id)
        guard first else { return }
        stopPreview()
        beginAudio()
        syncLocationPulse()
        lastPercent = -1; lastBody = ""; idleSince = nil
        ticker = Timer.publish(every: 2, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        isHolding = true
    }

    func stop(_ id: String) {
        guard holds.remove(id) != nil, holds.isEmpty else { return }
        teardown(announceFinish: true)
    }

    func begin(_ id: String) { start(id) }
    func end(_ id: String) { stop(id) }

    /// Call when the location keep-alive toggle flips while a hold is already active.
    func refreshLocationPulse() {
        guard isHolding else {
            stopLocationPulse()
            return
        }
        syncLocationPulse()
    }

    private func teardown(announceFinish: Bool) {
        // Keep persistent service holds (website decrypt worker) armed across install idle.
        let persistent = holds.intersection(Self.persistentHoldIDs)
        holds = persistent
        if !holds.isEmpty {
            // Still holding web-decrypt (etc.) — keep the audio session alive.
            idleSince = nil
            syncLocationPulse()
            guard announceFinish, UIApplication.shared.applicationState != .active else { return }
            let installer = NativeInstaller.shared
            if installer.stage == .done {
                post(id: "app.install.done", title: "Installed", body: "It's on your Home Screen.", quiet: false)
            }
            return
        }
        ticker = nil
        endAudio()
        stopLocationPulse()
        isHolding = false
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.bannerID])
        guard announceFinish, UIApplication.shared.applicationState != .active else { return }
        let installer = NativeInstaller.shared
        guard installer.stage == .done else { return }
        post(id: "app.install.done", title: "Installed", body: "It's on your Home Screen.", quiet: false)
    }

    // MARK: Optional location pulse (ULP)

    private func syncLocationPulse() {
        guard Self.locationKeepAliveEnabled, !holds.isEmpty else {
            stopLocationPulse()
            return
        }
        startLocationPulse()
    }

    private func startLocationPulse() {
        let status = locationManager.authorizationStatus
        switch status {
        case .notDetermined:
            locationManager.requestAlwaysAuthorization()
            return
        case .authorizedAlways, .authorizedWhenInUse:
            break
        default:
            stopLocationPulse()
            return
        }
        locationManager.startMonitoringSignificantLocationChanges()
        locationPulseActive = true
    }

    private func stopLocationPulse() {
        guard locationPulseActive else { return }
        locationManager.stopMonitoringSignificantLocationChanges()
        locationPulseActive = false
    }


    // MARK: Silent audio

    private func beginAudio() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: Self.songURL == nil ? [.mixWithOthers] : [])
        try? session.setActive(true)
        if !graphBuilt, let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1) {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: fmt)
            graphBuilt = true
        }
        playBackground()
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
                Task { @MainActor in self?.recoverAudio() }
            },
            nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.recoverAudio() }
            },
            nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.rebuildAudio() }
            },
            nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
                let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                Task { @MainActor in
                    guard let self, !self.holds.isEmpty else { return }
                    if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                        self.playSilence()
                    } else {
                        self.recoverAudio()
                    }
                }
            },
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.recoverAudio() }
            },
        ]
    }

    private func playBackground() {
        if let url = Self.songURL, let p = try? AVAudioPlayer(contentsOf: url) {
            p.numberOfLoops = -1
            p.volume = 1
            p.prepareToPlay()
            if p.play() { songPlayer = p; return }
        }
        songPlayer = nil
        playSilence()
    }

    /// Programmatic silence via AVAudioEngine — no bundled silent audio asset required.
    private func playSilence() {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100) else { return }
        buffer.frameLength = 44100
        if !engine.isRunning { try? engine.start() }
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
    }

    private func recoverAudio() {
        guard !holds.isEmpty else { return }
        resumeAttempts = 0
        attemptResume()
    }

    private func attemptResume() {
        guard !holds.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: Self.songURL == nil ? [.mixWithOthers] : [])
        do { try session.setActive(true) } catch {
            resumeAttempts += 1
            guard resumeAttempts < 6 else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                self?.attemptResume()
            }
            return
        }
        if let p = songPlayer {
            if !p.isPlaying { p.play() }
        } else {
            playSilence()
        }
    }

    private func rebuildAudio() {
        guard !holds.isEmpty else { return }
        player.stop(); engine.stop()
        songPlayer = nil
        graphBuilt = false
        engine.reset()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: Self.songURL == nil ? [.mixWithOthers] : [])
        try? session.setActive(true)
        if let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1) {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: fmt)
            graphBuilt = true
        }
        playBackground()
    }

    private func endAudio() {
        player.stop()
        engine.stop()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        if let fading = songPlayer {
            songPlayer = nil
            fading.setVolume(0, fadeDuration: 0.8)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                fading.stop()
                if self?.holds.isEmpty ?? true {
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
        } else {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: Progress banner (only while backgrounded)

    private func tick() {
        guard !holds.isEmpty else { return }
        let installer = NativeInstaller.shared
        let manager = DeviceInstallationManager.shared
        let working = installer.isActive || manager.pendingOperations > 0

        if let p = songPlayer {
            if !p.isPlaying { recoverAudio() }
        } else if !player.isPlaying || !engine.isRunning {
            recoverAudio()
        }

        let hasPersistent = !holds.isDisjoint(with: Self.persistentHoldIDs)
        if working || hasPersistent {
            // Website decrypt worker (and similar) stay armed until explicitly stopped.
            idleSince = nil
        } else if let t = idleSince, Date().timeIntervalSince(t) > 120 {
            teardown(announceFinish: false)
            return
        } else if idleSince == nil {
            idleSince = Date()
        }

        guard installer.isActive else { return }
        let percent = Int((min(max(installer.progress, 0), 1) * 100).rounded())
        let body = "\(percent)% · \(installer.stage.label.replacingOccurrences(of: "…", with: ""))"
        let title = "Installing"

        guard UIApplication.shared.applicationState != .active else { lastPercent = -1; return }
        guard percent != lastPercent || body != lastBody else { return }
        lastPercent = percent; lastBody = body
        post(id: Self.bannerID, title: title, body: body, quiet: true)
    }

    private func post(id: String, title: String, body: String, quiet: Bool) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        if quiet {
            if #available(iOS 15.0, *) { c.interruptionLevel = .passive }
        } else {
            c.sound = .default
        }
        let request = UNNotificationRequest(identifier: id, content: c, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
}

/// Minimal CLLocationManagerDelegate — auth changes restart the pulse when allowed.
private final class LocationPulseDelegate: NSObject, CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            BackgroundKeepAlive.shared.refreshLocationPulse()
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Ignore transient location errors; audio keep-alive remains primary.
    }
}
