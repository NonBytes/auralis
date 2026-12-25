import XCTest
import Foundation
import AVFoundation
@testable import Auralis

final class PEQAndDSPTests: XCTestCase {
    func testLegacyPEQBandDecodesDefaults() throws {
        let json = """
        {"id":"10000000-0000-0000-0000-000000000099","enabled":true,"type":"PK","frequency":1000,"gain":3.5,"q":1.2}
        """.data(using: .utf8)!
        let band = try JSONDecoder().decode(PEQBand.self, from: json)
        XCTAssertEqual(band.slope, 12)
        XCTAssertEqual(band.channel, .stereo)
        XCTAssertEqual(band.dynamicRangeDB, 0.0)
        XCTAssertEqual(band.dynamicThresholdDB, -18.0)
    }

    func testEnhancedEqualizerAPOParserAndRoundTrip() {
        let apoText = """
        Preamp: -4.2 dB
        # Comment line
        Channel: L
        Filter 1: ON PK Fc 1.5 kHz Gain +3.0 dB BW Oct 1.0
        Filter 2: OFF
        Filter 3: OFF NO Fc 60 Hz Q 8.0
        Channel: R
        Filter 4: ON LSC Fc 105 Hz Gain 5.0 dB S 0.71
        # Auralis-Slope: 24
        Filter 5: ON HPF Fc 40 Hz Q 0.71
        Channel: M
        Filter 6: ON BP Fc 1000 Hz Q 2.0
        Channel: S
        Filter 7: ON AP Fc 500 Hz Q 1.0
        """
        guard let parsed = PEQProfile.parseEqualizerAPO(apoText, name: "Test") else {
            XCTFail("Failed to parse valid EqualizerAPO text")
            return
        }
        XCTAssertEqual(parsed.preamp, -4.2, accuracy: 0.01)
        XCTAssertEqual(parsed.bands.count, 6)
        XCTAssertEqual(parsed.bands[0].frequency, 1500, accuracy: 0.1)
        XCTAssertEqual(parsed.bands[0].q, 1.414, accuracy: 0.02)
        XCTAssertEqual(parsed.bands[0].channel, .left)
        XCTAssertFalse(parsed.bands[1].enabled)
        XCTAssertEqual(parsed.bands[1].type, .notch)
        XCTAssertEqual(parsed.bands[2].channel, .right)
        XCTAssertEqual(parsed.bands[2].type, .lowShelf)
        XCTAssertEqual(parsed.bands[3].type, .highPass)
        XCTAssertEqual(parsed.bands[3].slope, 24)
        XCTAssertEqual(parsed.bands[4].channel, .mid)
        XCTAssertEqual(parsed.bands[4].type, .bandPass)
        XCTAssertEqual(parsed.bands[5].channel, .side)
        XCTAssertEqual(parsed.bands[5].type, .allPass)

        let exported = parsed.exportEqualizerAPO()
        let reparsed = PEQProfile.parseEqualizerAPO(exported, name: "RoundTrip")
        XCTAssertEqual(reparsed?.bands.count, parsed.bands.count)
        XCTAssertEqual(reparsed?.bands[3].slope, 24)
        XCTAssertEqual(reparsed?.bands[4].channel, .mid)
        XCTAssertEqual(reparsed?.bands[5].channel, .side)
    }

    func testSampleRatePreampHeadroomAndMultiSlope() {
        let hotProfile = PEQProfile(
            name: "Hot",
            preamp: 0.0,
            bands: [PEQBand(type: .peaking, frequency: 1000, gain: 6.0, q: 1.0)]
        )
        let rec48 = hotProfile.recommendedPreamp(sampleRate: 48_000)
        let rec96 = hotProfile.recommendedPreamp(sampleRate: 96_000)
        XCTAssertTrue(rec48 < -5.8 && rec48 > -6.6)
        XCTAssertTrue(rec96 < -5.8 && rec96 > -6.6)
        XCTAssertGreaterThan(hotProfile.headroomOvershootDB(sampleRate: 48_000), 5.5)

        let flat = PEQProfile(name: "Flat", preamp: 0, bands: [])
        let loud = PEQProfile(name: "Loud", preamp: 4.0, bands: [])
        XCTAssertEqual(loud.estimatedLoudnessDB() - flat.estimatedLoudnessDB(), 4.0, accuracy: 0.05)

        let hpf12 = PEQBand(type: .highPass, frequency: 200, gain: 0, q: 0.707, slope: 12)
        let hpf24 = PEQBand(type: .highPass, frequency: 200, gain: 0, q: 0.707, slope: 24)
        let tbl = BiquadFrequencyTable.table180(forSampleRate: 48_000)
        let lowSample = tbl.first { $0.freq >= 50 }!
        let m12 = hpf12.magnitudeDB(coeffs: hpf12.coefficients(), sample: lowSample)
        let m24 = hpf24.magnitudeDB(coeffs: hpf24.coefficients(), sample: lowSample)
        XCTAssertEqual(m24, 2.0 * m12, accuracy: 0.01)

        XCTAssertEqual(HarmanTargetCurve.db(at: 1000), 0.0, accuracy: 0.01)
        XCTAssertGreaterThan(HarmanTargetCurve.db(at: 60), 4.0)
    }

    func testAutoEQMatcherConverges() {
        let measLines = (0..<60).map { i -> String in
            let f = 20.0 * pow(1000.0, Double(i) / 59.0)
            let bump = 6.0 * exp(-pow(log2(f / 300.0) / 0.4, 2))
            let dip = -5.0 * exp(-pow(log2(f / 3000.0) / 0.5, 2))
            return String(format: "%.1f, %.2f", f, HarmanTargetCurve.db(at: f) + bump + dip)
        }.joined(separator: "\n")

        let pts = AutoEQMatcher.parseFRMeasurement(measLines)
        XCTAssertEqual(pts.count, 60)

        guard let result = AutoEQMatcher.matchCurve(measuredPoints: pts, target: .harmanOE, bandCount: 8, sampleRate: 48_000) else {
            XCTFail("AutoEQMatcher returned nil")
            return
        }
        XCTAssertLessThan(result.rmsErrorAfterDB, result.rmsErrorBeforeDB * 0.4)
    }

    func testFIRConvolutionUnitImpulseUnityGain() throws {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auralis-unit-impulse-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let sr = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let irBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
        irBuf.frameLength = 1024
        irBuf.floatChannelData![0][0] = 1.0
        irBuf.floatChannelData![1][0] = 1.0

        do {
            let fileSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let outFile = try AVAudioFile(forWriting: tmpURL, settings: fileSettings)
            try outFile.write(from: irBuf)
        }

        let fir = FIRConvolutionEngine()
        let meta = try fir.loadImpulseResponse(from: tmpURL, targetSampleRate: sr)
        XCTAssertEqual(meta.tapCount, 1024)
        XCTAssertTrue(fir.applyPendingIRIfNeeded())

        var inputs = [Double](repeating: 0, count: 2048)
        var maxErr = 0.0
        for n in 0..<2048 {
            let s = 0.5 * sin(2.0 * Double.pi * 1000.0 * Double(n) / sr)
            inputs[n] = s
            var l = s
            var r = s
            fir.processSample(xL: &l, xR: &r)
            if n >= 1024 {
                maxErr = max(maxErr, abs(l - inputs[n - 512]))
            }
        }
        XCTAssertLessThan(maxErr, 0.002)
    }

    func testCloudSyncMergeIsConflictFree() {
        let now = Date()
        let earlier = now.addingTimeInterval(-60)

        let pLocal = PEQProfile(name: "HD 800 S", preamp: -4.0, bands: [PEQBand(frequency: 100, gain: 2, q: 1)], isBuiltIn: false)
        let pRemoteNew = PEQProfile(name: "HD 800 S", preamp: -5.5, bands: [PEQBand(frequency: 100, gain: 4, q: 1)], isBuiltIn: false)
        let pRemoteOnly = PEQProfile(name: "AirPods Pro", preamp: -2.0, bands: [], isBuiltIn: false)

        let sharedID = UUID()
        let ev1 = ListeningPlayEvent(id: sharedID, videoId: "abc", title: "Song A", artist: "Artist", album: "", artworkURL: "", durationSeconds: 200, listenedSeconds: 180, playedAt: earlier)
        let evDup = ListeningPlayEvent(id: UUID(), videoId: "abc", title: "Song A", artist: "Artist", album: "", artworkURL: "", durationSeconds: 200, listenedSeconds: 180, playedAt: earlier.addingTimeInterval(2))
        let ev2 = ListeningPlayEvent(id: UUID(), videoId: "def", title: "Song B", artist: "Artist", album: "", artworkURL: "", durationSeconds: 210, listenedSeconds: 200, playedAt: now)

        let local = CloudSyncPayload(
            updatedAt: earlier,
            customProfiles: [pLocal],
            deviceBindings: ["dev1": DevicePEQBinding(deviceUID: "dev1", deviceName: "DAC", profileID: pLocal.id, profileName: pLocal.name)],
            appBindings: [:],
            listeningEvents: [ev1]
        )
        let remote = CloudSyncPayload(
            updatedAt: now,
            customProfiles: [pRemoteNew, pRemoteOnly],
            deviceBindings: [:],
            appBindings: ["spotify": AppPEQBinding(sourceID: "spotify", appName: "Spotify", profileID: pRemoteOnly.id, profileName: pRemoteOnly.name)],
            listeningEvents: [ev1, evDup, ev2]
        )

        let merged = CloudSyncService.merge(local: local, remote: remote)
        XCTAssertEqual(merged.customProfiles.count, 2)
        XCTAssertEqual(merged.customProfiles.first { $0.name == "HD 800 S" }?.preamp, -5.5)
        XCTAssertEqual(merged.deviceBindings.count, 1)
        XCTAssertEqual(merged.appBindings.count, 1)
        XCTAssertEqual(merged.listeningEvents.count, 2) // ev1 + ev2 (evDup deduped)
    }

    func testLyricsContentCodableRoundTrip() throws {
        let original: LyricsContent = .synced([
            LyricLine(id: 0, time: 1.25, text: "Hello, world"),
            LyricLine(id: 1, time: 5.5, text: "Second line")
        ])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(LyricsContent.self, from: data)
        XCTAssertEqual(original, decoded)
    }

    func testLastFmSignatureDeterminism() {
        let sig1 = ScrobbleService.lastFmSignature(
            params: ["method": "track.scrobble", "artist": "Test", "track": "Song", "api_key": "KEY", "format": "json"],
            secret: "SECRET"
        )
        let sig2 = ScrobbleService.lastFmSignature(
            params: ["track": "Song", "api_key": "KEY", "artist": "Test", "method": "track.scrobble"],
            secret: "SECRET"
        )
        XCTAssertEqual(sig1, sig2)
        XCTAssertEqual(sig1.count, 32)
    }

    func testStatsCSVExportAndRecentUniqueTracks() {
        let now = Date()
        let sampleEvents = [
            ListeningPlayEvent(videoId: "1", title: "Hello, \"World\"", artist: "Artist A", album: "Alb", artworkURL: "", durationSeconds: 200, listenedSeconds: 180, playedAt: now, source: "spotify"),
            ListeningPlayEvent(videoId: "1", title: "Hello, \"World\"", artist: "Artist A", album: "Alb", artworkURL: "", durationSeconds: 200, listenedSeconds: 190, playedAt: now.addingTimeInterval(-300), source: "spotify"),
            ListeningPlayEvent(videoId: "2", title: "Second", artist: "Artist B", album: "Alb", artworkURL: "", durationSeconds: 150, listenedSeconds: 150, playedAt: now.addingTimeInterval(-600), source: "appleMusic")
        ]
        XCTAssertEqual(ListeningStatsService.recentUniqueTracks(from: sampleEvents, limit: 5).count, 2)
        let csv = ListeningStatsService.exportCSV(events: sampleEvents)
        XCTAssertTrue(csv.contains("\"Hello, \"\"World\"\"\""))
        XCTAssertTrue(csv.contains("appleMusic"))
    }

    func testSimpleEQPresetsValidAndClipSafe() {
        XCTAssertEqual(SimpleEQPreset.all.count, 12)
        for preset in SimpleEQPreset.all {
            let profile48 = preset.makeProfile(sampleRate: 48_000)
            XCTAssertEqual(profile48.bands.count, 10, "\(preset.name) should have 10 bands")
            XCTAssertTrue(profile48.isSimple10BandGraphic, "\(preset.name) should be recognized as 10-band graphic EQ")
            XCTAssertTrue(preset.matches(profile48), "\(preset.name) should match its generated profile")
            XCTAssertLessThanOrEqual(profile48.headroomOvershootDB(sampleRate: 48_000), 0.05, "\(preset.name) must not clip at 48 kHz")

            let profile44 = preset.makeProfile(sampleRate: 44_100)
            XCTAssertLessThanOrEqual(profile44.headroomOvershootDB(sampleRate: 44_100), 0.05, "\(preset.name) must not clip at 44.1 kHz")
        }
    }

    func testBookmarkKeyFormattingAndCrossAppQuery() {
        XCTAssertEqual(TrackBookmarkService.trackKey(title: "  Song A ", artist: "Artist B"), "song a|artist b")
        XCTAssertEqual(TrackBookmarkService.formatTimestamp(102.9), "1:42")
        XCTAssertEqual(TrackBookmarkService.formatTimestamp(0), "0:00")
        XCTAssertEqual(PlaybackRouter.crossAppSearchQuery(title: "Come Over", artist: "Artist"), "Artist Come Over")
        XCTAssertEqual(PlaybackRouter.crossAppSearchQuery(title: "Only Title", artist: "  "), "Only Title")
        XCTAssertEqual(AmbientScene.presets.count, 4)
        XCTAssertEqual(AmbientChannel.allCases.count, 6)
    }

    func testAmbientDSPLimiterBoundsAndCustomPresetCodable() throws {
        let state = AmbientDSPState()
        state.masterGain = 1.0
        state.gRain = 1.0
        state.gBrown = 1.0
        state.gPink = 1.0
        state.gWind = 1.0
        state.gOcean = 1.0
        state.gFire = 1.0
        var maxSample: Float = 0
        for _ in 0..<4096 {
            let (l, r) = state.renderSample(sampleRate: 48_000)
            XCTAssertFalse(l.isNaN || l.isInfinite)
            XCTAssertFalse(r.isNaN || r.isInfinite)
            maxSample = max(maxSample, max(abs(l), abs(r)))
        }
        XCTAssertLessThanOrEqual(maxSample, 0.71)
        XCTAssertGreaterThan(maxSample, 0.01)

        let preset = CustomAmbientPreset(name: "Late Coding", levels: ["rain": 0.5, "brownNoise": 0.3])
        let encoded = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(CustomAmbientPreset.self, from: encoded)
        XCTAssertEqual(preset, decoded)
    }

    @MainActor
    func testSleepTimerAfterTracksStateTransitions() {
        let playback = PlaybackState()
        playback.title = "Track 1"
        playback.artist = "Artist"
        let settings = AppSettings()
        let web = WebViewController(playbackState: playback)
        let ext = ExternalPlayerBridge(playbackState: playback)
        let router = PlaybackRouter(settings: settings, playbackState: playback, webViewController: web, externalBridge: ext)
        let sleep = SleepTimerService(playbackState: playback, router: router)

        sleep.startAfterTracks(3)
        XCTAssertTrue(sleep.isActive)
        XCTAssertEqual(sleep.remainingTrackCount, 3)
        XCTAssertEqual(sleep.statusLabel, "After 3 tracks")

        sleep.startAfterTracks(1)
        XCTAssertTrue(sleep.isEndOfTrack)
        sleep.cancel()
        XCTAssertFalse(sleep.isActive)
        XCTAssertNil(sleep.statusLabel)
    }

    func testTrackMemorySafeListeningLRCAndHabitsHelpers() {
        let entry = TrackMemoryEntry(
            key: TrackMemoryService.trackKey(title: "  My Song ", artist: "My Artist "),
            title: "My Song",
            artist: "My Artist",
            volumeOverride: 65,
            playbackRate: 1.25,
            introSkipSeconds: 12,
            outroSkipSeconds: 8,
            peqProfileID: nil
        )
        XCTAssertEqual(entry.key, "my song|my artist")
        XCTAssertTrue(entry.hasAnySetting)
        XCTAssertEqual(entry.summaryBadges.count, 4)

        let empty = TrackMemoryEntry(key: "x|y", title: "X", artist: "Y")
        XCTAssertFalse(empty.hasAnySetting)

        XCTAssertTrue(SafeListeningService.isLikelyHeadphoneDevice(name: "AirPods Pro"))
        XCTAssertTrue(SafeListeningService.isLikelyHeadphoneDevice(name: "FiiO K7 USB DAC"))
        XCTAssertFalse(SafeListeningService.isLikelyHeadphoneDevice(name: "MacBook Pro Speakers"))

        let lrc = LyricsService.exportLRC(
            title: "Demo",
            artist: "Tester",
            album: "EP",
            lines: [
                LyricLine(id: 0, time: 0.0, text: "First line"),
                LyricLine(id: 1, time: 65.5, text: "Second line")
            ],
            translatedLines: [1: "บรรทัดที่สอง"]
        )
        XCTAssertTrue(lrc.contains("[ti:Demo]"))
        XCTAssertTrue(lrc.contains("[00:00.00]First line"))
        XCTAssertTrue(lrc.contains("[01:05.50]Second line"))
        XCTAssertTrue(lrc.contains("[01:05.50]บรรทัดที่สอง"))

        let now = Date()
        let cal = Calendar.current
        let evening = cal.date(bySettingHour: 20, minute: 0, second: 0, of: now)!
        let oldDate = cal.date(byAdding: .day, value: -45, to: now)!
        let events = [
            ListeningPlayEvent(videoId: "a", title: "S1", artist: "Alpha", album: "", artworkURL: "", durationSeconds: 200, listenedSeconds: 180, playedAt: evening),
            ListeningPlayEvent(videoId: "b", title: "S2", artist: "Alpha", album: "", artworkURL: "", durationSeconds: 200, listenedSeconds: 180, playedAt: evening),
            ListeningPlayEvent(videoId: "c", title: "S3", artist: "Beta", album: "", artworkURL: "", durationSeconds: 200, listenedSeconds: 180, playedAt: oldDate)
        ]
        let leaders = ListeningStatsService.monthlyTopArtists(from: events, referenceDate: now, limit: 3)
        XCTAssertEqual(leaders.count, 1)
        XCTAssertEqual(leaders.first?.artist, "Alpha")
        XCTAssertEqual(leaders.first?.playCount, 2)
        XCTAssertEqual(ListeningStatsService.peakTimeOfDayLabel(from: events), "Evening (17–22)")
    }

    func testCloudSyncPersonalDataMergeAndMoodModes() {
        let now = Date()
        let earlier = now.addingTimeInterval(-120)

        let memOld = TrackMemoryEntry(key: "a|b", title: "A", artist: "B", volumeOverride: 50, updatedAt: earlier)
        let memNew = TrackMemoryEntry(key: "a|b", title: "A", artist: "B", volumeOverride: 75, updatedAt: now)
        let bm1 = TrackBookmark(trackKey: "a|b", title: "A", artist: "B", timestamp: 30, note: "Chorus")
        let bm2 = TrackBookmark(trackKey: "c|d", title: "C", artist: "D", timestamp: 90, note: "Solo")
        let amb1 = CustomAmbientPreset(name: "Rainy Desk", levels: ["rain": 0.6])

        let local = CloudSyncPayload(
            updatedAt: earlier,
            customProfiles: [],
            deviceBindings: [:],
            appBindings: [:],
            listeningEvents: [],
            trackMemories: [memOld],
            bookmarks: [bm1],
            customAmbientPresets: [amb1]
        )
        let remote = CloudSyncPayload(
            updatedAt: now,
            customProfiles: [],
            deviceBindings: [:],
            appBindings: [:],
            listeningEvents: [],
            trackMemories: [memNew],
            bookmarks: [bm1, bm2],
            customAmbientPresets: [amb1]
        )

        let merged = CloudSyncService.merge(local: local, remote: remote)
        XCTAssertEqual(merged.trackMemories?.count, 1)
        XCTAssertEqual(merged.trackMemories?.first?.volumeOverride, 75)
        XCTAssertEqual(merged.bookmarks?.count, 2)
        XCTAssertEqual(merged.customAmbientPresets?.count, 1)
        XCTAssertEqual(MoodMode.builtIns.count, 4)
    }

    func testURLSchemeParsingAllRoutes() {
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://playpause")!), .playPause)
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://volume/42")!), .volume(42))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://volume?value=150")!), .volume(100))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://source/spotify")!), .source(.spotify))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://source/apple")!), .source(.appleMusic))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://mood/late-night")!), .mood("late-night"))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://ambient/focus-rain")!), .ambient("focus-rain"))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://duck")!), .duck(nil))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://duck?enabled=true")!), .duck(true))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://nightmode?enabled=off")!), .nightMode(false))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://peq/profile?name=HD%20800")!), .peqProfile("HD 800"))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://focus/start?minutes=50")!), .focusStart(minutes: 50))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://focus/stop")!), .focusStop)
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://library/bookmarks")!), .library(.bookmarks))
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://stats")!), .stats)
        XCTAssertNil(AuralisURLParser.parse(URL(string: "https://example.com/play")!))
    }

    func testGlobalHotKeyMapLegacyDecodeDefaults() throws {
        let b = GlobalHotKeyBinding(keyCode: 49, modifiers: 6144)
        let oldJSON = try JSONEncoder().encode([
            "playPause": b,
            "nextTrack": b,
            "previousTrack": b,
            "toggleMiniPlayer": b,
            "toggleMainWindow": b
        ])
        let decoded = try JSONDecoder().decode(GlobalHotKeyMap.self, from: oldJSON)
        XCTAssertEqual(decoded.toggleAmbientMixer, GlobalHotKeyMap.defaults.toggleAmbientMixer)
        XCTAssertEqual(decoded.toggleDesktopLyrics, GlobalHotKeyMap.defaults.toggleDesktopLyrics)
        XCTAssertEqual(decoded.toggleDuck, GlobalHotKeyMap.defaults.toggleDuck)
    }

    func testAppBackupPayloadLegacyDecodeDefaults() throws {
        let profile = PEQProfile(name: "Flat", preamp: 0, bands: [])
        let legacyJSON: [String: Any] = [
            "version": 1,
            "exportedAt": 0,
            "appTheme": "system",
            "alwaysOnTop": false,
            "miniPlayerOnAllSpaces": true,
            "confirmQuitWhenPlaying": true,
            "showTrackInMenuBar": false,
            "startHiddenInMenuBar": false,
            "globalShortcutsEnabled": true,
            "songNotificationsEnabled": true,
            "sponsorBlockEnabled": true,
            "autoSwitchPEQByDevice": true,
            "autoPauseOnLock": true,
            "autoPauseOnDeviceChange": true,
            "dynamicHUDEnabled": true,
            "perDeviceVolumeEnabled": false,
            "savedDeviceVolumes": [:],
            "skipSilenceEnabled": false,
            "loudnessNormalizationEnabled": false,
            "crossfeedMode": "off",
            "stereoBalance": 0.0,
            "monoAudioEnabled": false,
            "stereoWidth": 1.0,
            "tubeWarmth": 0.0,
            "toneBassDB": 0.0,
            "toneTrebleDB": 0.0,
            "showSpectrumAnalyzer": true,
            "globalHotKeys": try JSONSerialization.jsonObject(with: JSONEncoder().encode(GlobalHotKeyMap.defaults)),
            "audioOnlyMode": false,
            "playbackRate": 1.0,
            "preservesPitch": true,
            "lyricsAlwaysOnTop": false,
            "lyricsFontSize": 18.0,
            "lyricsShowRomanization": false,
            "lyricsTrackOffsets": [:],
            "discordRPCEnabled": false,
            "discordClientID": "",
            "peqEnabled": true,
            "customProfiles": [],
            "slotAProfile": try JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)),
            "slotBProfile": try JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)),
            "deviceBindings": [:],
            "listeningEvents": []
        ]
        let data = try JSONSerialization.data(withJSONObject: legacyJSON)
        let decoded = try JSONDecoder().decode(AppBackupPayload.self, from: data)
        XCTAssertNil(decoded.nightModeEnabled)
        XCTAssertNil(decoded.trackMemories)
        XCTAssertNil(decoded.bookmarks)
        XCTAssertNil(decoded.customAmbientPresets)
        XCTAssertTrue(decoded.peqEnabled)
    }

    func testSampleRateMatchingAndMusicSourceHelpers() {
        let ranges: [(min: Double, max: Double)] = [
            (44_100, 44_100), (48_000, 48_000), (88_200, 88_200), (96_000, 96_000), (192_000, 192_000)
        ]
        XCTAssertEqual(NativeAudioDSPService.nearestSupportedSampleRate(target: 96_000, supportedRanges: ranges), 96_000)
        XCTAssertEqual(NativeAudioDSPService.nearestSupportedSampleRate(target: 44_100, supportedRanges: [(48_000, 48_000), (88_200, 88_200), (96_000, 96_000)]), 88_200)
        XCTAssertNil(NativeAudioDSPService.nearestSupportedSampleRate(target: 96_000, supportedRanges: []))

        XCTAssertTrue(MusicSource.youtubeMusic.isBuiltInSource)
        XCTAssertFalse(MusicSource.youtubeMusic.isExternalApp)
        XCTAssertTrue(MusicSource.localFiles.isBuiltInSource)
        XCTAssertFalse(MusicSource.localFiles.isExternalApp)
        XCTAssertTrue(MusicSource.spotify.isExternalApp)
        XCTAssertTrue(MusicSource.appleMusic.isExternalApp)
        XCTAssertTrue(MusicSource.tidal.isExternalApp)
        XCTAssertEqual(MusicSource.tidal.externalBundleID, "com.tidal.desktop")
        XCTAssertEqual(MusicSource.spotify.shortcutHint, "⌥⌘2")
        XCTAssertEqual(MusicSource.tidal.shortcutHint, "⌥⌘4")
        XCTAssertEqual(MusicSource.localFiles.shortcutHint, "⌥⌘5")

        let hiRes = LocalAudioTrack(filePath: "/tmp/test.flac", title: "Test", artist: "Artist", album: "Alb", duration: 245, sampleRate: 96_000, bitDepth: 24, channels: 2, codecLabel: "FLAC", fileSizeBytes: 28_730_982)
        XCTAssertTrue(hiRes.isHiRes)
        XCTAssertEqual(hiRes.formatBadge, "FLAC · 24-bit · 96 kHz")
        XCTAssertEqual(hiRes.formattedDuration, "4:05")
        XCTAssertEqual(hiRes.fileSizeLabel, "27.4 MB")
        XCTAssertEqual(hiRes.estimatedBitrateLabel, "938 kbps")

        let cdTrack = LocalAudioTrack(filePath: "/tmp/cd.m4a", title: "CD", artist: "Artist", album: "", duration: 180, sampleRate: 44_100, bitDepth: 16, channels: 2, codecLabel: "ALAC")
        XCTAssertFalse(cdTrack.isHiRes)
        XCTAssertEqual(cdTrack.formatBadge, "ALAC · 16-bit · 44.1 kHz")
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://source/local")!), .source(.localFiles))
    }

    func testLocalAPISecurityValidators() {
        let token = String(repeating: "a1b2c3d4", count: 8)

        // Valid request parsing
        let rawOK = "GET /api/status HTTP/1.1\r\nHost: 127.0.0.1:26538\r\nAuthorization: Bearer \(token)\r\n\r\n"
        guard case .success(let req) = LocalAPISecurity.parseRequest(rawOK) else {
            return XCTFail("Expected valid HTTP request")
        }
        XCTAssertEqual(req.method, "GET")
        XCTAssertEqual(req.target, "/api/status")
        XCTAssertNil(LocalAPISecurity.validateOriginAndHost(headers: req.headers, port: 26538))
        XCTAssertTrue(LocalAPISecurity.isAuthorized(headers: req.headers, expectedToken: token))

        // X-Auralis-Token header support & wrong token rejection
        XCTAssertTrue(LocalAPISecurity.isAuthorized(headers: ["x-auralis-token": token], expectedToken: token))
        XCTAssertFalse(LocalAPISecurity.isAuthorized(headers: ["authorization": "Bearer wrong"], expectedToken: token))
        XCTAssertFalse(LocalAPISecurity.isAuthorized(headers: [:], expectedToken: token))
        XCTAssertFalse(LocalAPISecurity.isAuthorized(headers: ["authorization": "Bearer "], expectedToken: ""))

        // Constant-time comparison
        XCTAssertTrue(LocalAPISecurity.constantTimeEquals(token, token))
        XCTAssertFalse(LocalAPISecurity.constantTimeEquals(token, token + "0"))
        XCTAssertFalse(LocalAPISecurity.constantTimeEquals("abc", "abd"))

        // DNS rebinding Host header blocking
        XCTAssertEqual(LocalAPISecurity.validateOriginAndHost(headers: ["host": "evil.example:26538"], port: 26538)?.0, 403)
        XCTAssertEqual(LocalAPISecurity.validateOriginAndHost(headers: ["host": "127.0.0.1:9999"], port: 26538)?.0, 403)
        XCTAssertEqual(LocalAPISecurity.validateOriginAndHost(headers: [:], port: 26538)?.0, 403)
        XCTAssertNil(LocalAPISecurity.validateOriginAndHost(headers: ["host": "localhost:26538"], port: 26538))
        XCTAssertNil(LocalAPISecurity.validateOriginAndHost(headers: ["host": "[::1]:26538"], port: 26538))

        // Browser CSRF / cross-site fetch blocking
        XCTAssertEqual(LocalAPISecurity.validateOriginAndHost(headers: ["host": "127.0.0.1:26538", "origin": "https://evil.example"], port: 26538)?.0, 403)
        XCTAssertEqual(LocalAPISecurity.validateOriginAndHost(headers: ["host": "127.0.0.1:26538", "sec-fetch-site": "cross-site"], port: 26538)?.0, 403)
        XCTAssertNil(LocalAPISecurity.validateOriginAndHost(headers: ["host": "127.0.0.1:26538", "sec-fetch-site": "none"], port: 26538))

        // Duplicate security header smuggling & invalid target paths
        let dupHost = "GET /api/status HTTP/1.1\r\nHost: 127.0.0.1:26538\r\nHost: evil.com\r\n\r\n"
        if case .failure(let err) = LocalAPISecurity.parseRequest(dupHost) {
            XCTAssertEqual(err.statusCode, 400)
        } else {
            XCTFail("Duplicate Host should be rejected")
        }

        let proxyURI = "GET http://evil.com/ HTTP/1.1\r\nHost: 127.0.0.1:26538\r\n\r\n"
        if case .failure(let err) = LocalAPISecurity.parseRequest(proxyURI) {
            XCTAssertEqual(err.statusCode, 400)
        } else {
            XCTFail("Proxy-form URI should be rejected")
        }

        let longURI = "GET /" + String(repeating: "a", count: LocalAPISecurity.maxURILength + 10) + " HTTP/1.1\r\nHost: 127.0.0.1:26538\r\n\r\n"
        if case .failure(let err) = LocalAPISecurity.parseRequest(longURI) {
            XCTAssertEqual(err.statusCode, 414)
        } else {
            XCTFail("Overlong URI should return 414")
        }

        let tokenGen = AppSettings.generateLocalAPIToken()
        XCTAssertEqual(tokenGen.count, 64)
        XCTAssertNotEqual(tokenGen, AppSettings.generateLocalAPIToken())
    }

    func testTidalMediaBridgeParsersAndURLScheme() {
        XCTAssertEqual(AuralisURLParser.parse(URL(string: "auralis://source/tidal")!), .source(.tidal))

        // Valid TIDAL JSON payload
        let tidalJSON = """
        {"bundleIdentifier":"com.tidal.desktop","title":"Nights","artist":"Frank Ocean","album":"Blonde","duration":307.5,"elapsedTime":42.2,"playing":true}
        """
        let snap = TidalMediaBridge.parseMediaControlJSON(tidalJSON, persistArtwork: false)
        XCTAssertEqual(snap?.title, "Nights")
        XCTAssertEqual(snap?.artist, "Frank Ocean")
        XCTAssertEqual(snap?.album, "Blonde")
        XCTAssertEqual(snap?.duration, 307.5)
        XCTAssertEqual(snap?.elapsedTime, 42.2)
        XCTAssertEqual(snap?.isPlaying, true)

        // Rejects non-TIDAL bundle ID so Spotify/YT Music never bleed into TIDAL deck
        let spotifyJSON = """
        {"bundleIdentifier":"com.spotify.client","title":"Other","artist":"Band","playing":true}
        """
        XCTAssertNil(TidalMediaBridge.parseMediaControlJSON(spotifyJSON, persistArtwork: false))

        // nowplaying-cli parser
        let cliOut = "Midnight City\nM83\nHurry Up, We're Dreaming\n243.0\n15.5\n1\n"
        let cliSnap = TidalMediaBridge.parseNowPlayingCLI(cliOut)
        XCTAssertEqual(cliSnap?.title, "Midnight City")
        XCTAssertEqual(cliSnap?.artist, "M83")
        XCTAssertEqual(cliSnap?.isPlaying, true)
        XCTAssertEqual(cliSnap?.duration, 243.0)

        // media-control stream envelope + partial diff merging
        let streamFull = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.tidal.desktop","title":"Time","artist":"Hans Zimmer","album":"Inception","duration":275.0,"elapsedTime":10.0,"playing":true}}"#
        let fullSnap = TidalMediaBridge.parseStreamLineJSON(streamFull, persistArtwork: false)
        XCTAssertEqual(fullSnap?.title, "Time")
        XCTAssertEqual(fullSnap?.isPlaying, true)

        let streamDiff = #"{"type":"data","diff":true,"payload":{"elapsedTime":88.5,"playing":false}}"#
        let merged = TidalMediaBridge.parseStreamLineJSON(streamDiff, previous: fullSnap, persistArtwork: false)
        XCTAssertEqual(merged?.title, "Time")
        XCTAssertEqual(merged?.artist, "Hans Zimmer")
        XCTAssertEqual(merged?.elapsedTime, 88.5)
        XCTAssertEqual(merged?.isPlaying, false)

        // Detects when another app took over MediaRemote so TIDAL triggers a targeted paused-state poll
        let otherStream = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"Other","playing":true}}"#
        XCTAssertTrue(TidalMediaBridge.isNonTidalStreamLine(otherStream))
        XCTAssertFalse(TidalMediaBridge.isNonTidalStreamLine(streamFull))
        XCTAssertFalse(TidalMediaBridge.isNonTidalStreamLine(streamDiff))

        let nonTidalStream = #"{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","title":"Wrong","playing":true}}"#
        XCTAssertNil(TidalMediaBridge.parseStreamLineJSON(nonTidalStream, previous: fullSnap, persistArtwork: false))

        // Array payload from `media-control get --bundle-id=com.tidal.desktop` + live timestamp elapsed calculation
        let refNow = ISO8601DateFormatter().date(from: "2026-12-25T10:13:17Z")!
        let arrayJSON = #"[{"bundleIdentifier":"com.tidal.desktop","title":"EASY","artist":"LE SSERAFIM","album":"EASY","duration":164.5,"elapsedTime":0,"playbackRate":1,"timestamp":"2026-12-25T10:12:47Z","playing":true}]"#
        let arrSnap = TidalMediaBridge.parseMediaControlJSON(arrayJSON, persistArtwork: false, now: refNow)
        XCTAssertEqual(arrSnap?.title, "EASY")
        XCTAssertEqual(arrSnap?.elapsedTime ?? -1, 30.0, accuracy: 0.1)

        // Active client guard prevents pausing YouTube Music / Spotify / Apple Music / Local when TIDAL isn't active
        XCTAssertTrue(TidalMediaBridge.isActiveMediaRemoteClientTidal(#"{"bundleIdentifier":"com.tidal.desktop","playing":true}"#))
        XCTAssertFalse(TidalMediaBridge.isActiveMediaRemoteClientTidal(#"{"bundleIdentifier":"com.nonbytes.auralis","playing":true}"#))
        XCTAssertFalse(TidalMediaBridge.isActiveMediaRemoteClientTidal(#"{"bundleIdentifier":"com.spotify.client","playing":true}"#))
        XCTAssertFalse(TidalMediaBridge.isActiveMediaRemoteClientTidal(#"{"bundleIdentifier":"com.apple.Music","playing":true}"#))

        // Universal TIDAL search URL helper
        XCTAssertEqual(
            ExternalPlayerBridge.tidalSearchURL(query: "LE SSERAFIM HOT")?.absoluteString,
            "https://listen.tidal.com/search?q=LE%20SSERAFIM%20HOT"
        )
        XCTAssertNil(ExternalPlayerBridge.tidalSearchURL(query: "   "))
    }

    func testUpdateCheckURLAllowList() {
        XCTAssertTrue(UpdateCheckService.isSafeGitHubURL(URL(string: "https://github.com/NonBytes/auralis/releases/tag/v1.7.0")!))
        XCTAssertTrue(UpdateCheckService.isSafeGitHubURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/test.zip")!))
        XCTAssertFalse(UpdateCheckService.isSafeGitHubURL(URL(string: "http://github.com/NonBytes/auralis/releases")!))
        XCTAssertFalse(UpdateCheckService.isSafeGitHubURL(URL(string: "https://evil.example/github.com/app.dmg")!))
        XCTAssertFalse(UpdateCheckService.isSafeGitHubURL(URL(string: "file:///Applications/Evil.app")!))

        // Smart local autoplay matching (exact title+artist -> exact title -> partial)
        let library = [
            LocalAudioTrack(filePath: "/a.flac", title: "HOT (Remix)", artist: "Other", album: "", duration: 180, sampleRate: 44_100, bitDepth: 16, channels: 2, codecLabel: "FLAC"),
            LocalAudioTrack(filePath: "/b.flac", title: "HOT", artist: "LE SSERAFIM", album: "HOT", duration: 144, sampleRate: 96_000, bitDepth: 24, channels: 2, codecLabel: "FLAC")
        ]
        XCTAssertEqual(LocalLosslessPlayerService.findBestMatchIndex(in: library, title: "hot", artist: "LE SSERAFIM"), 1)
        XCTAssertEqual(LocalLosslessPlayerService.findBestMatchIndex(in: library, title: "HOT", artist: ""), 1)
        XCTAssertNil(LocalLosslessPlayerService.findBestMatchIndex(in: library, title: "Nonexistent", artist: "Nobody"))
    }

    @MainActor
    func testVisibleMusicSourcesInvariant() {
        let s = AppSettings()
        let prevHidden = s.hiddenMusicSources
        let prevActive = s.activeMusicSource
        defer {
            s.hiddenMusicSources = prevHidden
            s.activeMusicSource = prevActive
        }

        s.hiddenMusicSources = []
        XCTAssertEqual(s.orderedVisibleSources.count, MusicSource.allCases.count)

        s.setSourceVisible(.tidal, false)
        XCTAssertFalse(s.isSourceVisible(.tidal))
        XCTAssertEqual(s.orderedVisibleSources.count, MusicSource.allCases.count - 1)

        // Hide all but one -> cannot hide the last remaining tab
        for src in MusicSource.allCases where src != .spotify {
            s.setSourceVisible(src, false)
        }
        XCTAssertEqual(s.orderedVisibleSources, [.spotify])
        s.setSourceVisible(.spotify, false)
        XCTAssertEqual(s.orderedVisibleSources, [.spotify])
    }

    func testLyricsTranslationHelpers() {
        XCTAssertEqual(LyricsService.detectSourceLanguage(for: "사랑해요"), "ko")
        XCTAssertEqual(LyricsService.detectSourceLanguage(for: "愛している"), "ja")
        XCTAssertEqual(LyricsService.detectSourceLanguage(for: "สวัสดีครับ"), "th")
        XCTAssertEqual(LyricsService.detectSourceLanguage(for: "I love the night sky"), "en")

        let chunks = LyricsService.buildMyMemoryChunks(from: [
            "Hello world",
            "♪",
            String(repeating: "가", count: 100), // 300 UTF-8 bytes
            String(repeating: "나", count: 100)  // 300 UTF-8 bytes -> must split
        ], maxBytes: 380, maxLines: 8)
        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks[0].count, 2)

        let okJSON = Data(#"{"responseData":{"translatedText":"สวัสดี"},"quotaFinished":false,"responseStatus":200}"#.utf8)
        let ok = LyricsService.parseMyMemoryResponse(okJSON)
        XCTAssertEqual(ok.text, "สวัสดี")
        XCTAssertFalse(ok.quotaFinished)
        XCTAssertEqual(ok.status, 200)

        let quotaJSON = Data(#"{"responseData":{"translatedText":""},"quotaFinished":true,"responseStatus":429}"#.utf8)
        let quota = LyricsService.parseMyMemoryResponse(quotaJSON)
        XCTAssertTrue(quota.quotaFinished)
        XCTAssertEqual(quota.status, 429)
    }

    func testAudiophileDSPExtensionsAndReplayGain() {
        // Polarity & TPDF Dither amplitudes
        XCTAssertEqual(PolarityInvertMode.off.next, .both)
        XCTAssertEqual(PolarityInvertMode.right.next, .off)
        XCTAssertEqual(TPDFDitherMode.off.lsbAmplitude, 0.0)
        XCTAssertGreaterThan(TPDFDitherMode.bit16.lsbAmplitude, TPDFDitherMode.bit24.lsbAmplitude)

        // ReplayGain anti-clipping headroom cap
        let hot = ReplayGainTags(trackGainDB: 6.0, albumGainDB: -3.0, trackPeak: 0.9, albumPeak: 0.8)
        let cappedTrack = hot.linearGain(mode: .track)
        XCTAssertLessThanOrEqual(cappedTrack * 0.9, 0.991)
        let albumGain = hot.linearGain(mode: .album)
        XCTAssertEqual(albumGain, Float(pow(10.0, -3.0 / 20.0)), accuracy: 0.001)
        XCTAssertEqual(hot.linearGain(mode: .off), 1.0)

        // FLAC Vorbis comment parser
        var flac = Data([0x66, 0x4C, 0x61, 0x43]) // "fLaC"
        var block = Data()
        func appendU32LE(_ v: UInt32, to d: inout Data) {
            d.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
        }
        appendU32LE(4, to: &block); block.append(Data("test".utf8))
        let comments = ["REPLAYGAIN_TRACK_GAIN=-7.50 dB", "REPLAYGAIN_TRACK_PEAK=0.98"]
        appendU32LE(UInt32(comments.count), to: &block)
        for c in comments {
            let b = Data(c.utf8)
            appendU32LE(UInt32(b.count), to: &block)
            block.append(b)
        }
        flac.append(0x84) // isLast=1, type=4
        flac.append(contentsOf: [UInt8((block.count >> 16) & 0xFF), UInt8((block.count >> 8) & 0xFF), UInt8(block.count & 0xFF)])
        flac.append(block)
        let parsed = ReplayGainTags.parseFLACVorbisComments(flac)
        XCTAssertEqual(parsed.trackGainDB ?? 0, -7.50, accuracy: 0.001)
        XCTAssertEqual(parsed.trackPeak ?? 0, 0.98, accuracy: 0.001)

        // 4× Oversampled True Peak catches inter-sample peaks above 1.0
        let tp = AudiophileMeterMath.truePeak4x(ym1: -0.9, y0: 0.9, y1: 0.9, y2: -0.9)
        XCTAssertGreaterThan(tp, 1.05)

        // M3U8 round-trip
        let sampleTrack = LocalAudioTrack(
            filePath: "/Music/Track 1.flac", title: "Track 1", artist: "Artist", album: "Album",
            duration: 185.0, sampleRate: 96000, bitDepth: 24, channels: 2, codecLabel: "FLAC"
        )
        let m3u = LocalPlaylistIO.exportM3U8(tracks: [sampleTrack])
        let urls = LocalPlaylistIO.parseM3U8(m3u, baseDirectory: nil)
        XCTAssertEqual(urls.map(\.path), ["/Music/Track 1.flac"])

        // TPDF PRNG stays strictly within [-1, +1]
        var prng = FastTPDFPRNG()
        for _ in 0..<256 {
            let s = prng.nextTriangular()
            XCTAssertGreaterThanOrEqual(s, -1.0)
            XCTAssertLessThanOrEqual(s, 1.0)
        }
    }

    func testMSEBAAFilterDSDAndMQA() {
        // MSEB neutral = 0 stages & unity preamp
        let neutral = MSEBSettings.neutral.compile(sampleRate: 48_000)
        XCTAssertTrue(neutral.stages.isEmpty)
        XCTAssertEqual(neutral.preampLinear, 1.0, accuracy: 1e-6)

        // Active MSEB preset compiles finite biquad stages with anti-clip headroom
        let warm = MSEBSettings.presets[1].settings.compile(sampleRate: 96_000)
        XCTAssertFalse(warm.stages.isEmpty)
        XCTAssertLessThan(warm.preampLinear, 1.0)
        for st in warm.stages {
            XCTAssertTrue(st.b0.isFinite && st.a1.isFinite && st.a2.isFinite)
        }

        // Low-pass antialiasing filter stage counts
        XCTAssertEqual(AntialiasingFilterMode.off.biquadStages(sampleRate: 48_000).count, 0)
        XCTAssertEqual(AntialiasingFilterMode.steep.biquadStages(sampleRate: 48_000).count, 4)
        XCTAssertEqual(AntialiasingFilterMode.minPhase.biquadStages(sampleRate: 48_000).count, 2)
        XCTAssertEqual(AntialiasingFilterMode.slowRollOff.biquadStages(sampleRate: 48_000).count, 1)

        // Synthetic DSF header parser (DSD64 stereo, 4096-byte block)
        var dsf = Data()
        func u32(_ v: UInt32) {
            dsf.append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
        }
        func u64(_ v: UInt64) { u32(UInt32(v & 0xFFFF_FFFF)); u32(UInt32(v >> 32)) }
        dsf.append(Data("DSD ".utf8)); u64(28); u64(1000); u64(0)
        dsf.append(Data("fmt ".utf8)); u64(52); u32(1); u32(0); u32(2); u32(2); u32(2_822_400); u32(1); u64(2_822_400); u32(4096); u32(0)
        dsf.append(Data("data".utf8)); u64(12 + 705_600)
        let dsdInfo = DSDDecoder.parseDSFHeader(dsf)
        XCTAssertEqual(dsdInfo?.badgeLabel, "DSD64")
        XCTAssertEqual(dsdInfo?.channels, 2)
        XCTAssertEqual(dsdInfo?.outputPCMSampleRate, 88_200)
        XCTAssertEqual(dsdInfo?.durationSeconds ?? 0, 1.0, accuracy: 0.001)

        // MQA marker detection in FLAC metadata
        let mqaFlac = Data("fLaC\0\0\0\u{10}MQAENCODER=MQA Encode".utf8)
        let cleanFlac = Data("fLaC\0\0\0\u{10}ARTIST=Illit".utf8)
        XCTAssertTrue(ReplayGainTags.detectMQAMarker(inFLACData: mqaFlac))
        XCTAssertFalse(ReplayGainTags.detectMQAMarker(inFLACData: cleanFlac))
    }
}
