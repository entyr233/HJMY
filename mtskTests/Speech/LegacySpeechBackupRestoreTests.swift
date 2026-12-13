import Foundation
import Testing
@testable import mtsk

@MainActor
struct LegacySpeechBackupRestoreTests {
    @Test func restoresLegacySettingsAfterProfileStoreHasLoaded() throws {
        let suite = "legacy-tts-restore-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TTSProfileStore(defaults: defaults, premiumGateProvider: { nil })
        #expect(defaults.bool(forKey: "com.mtsk.tts.legacy_speech_migrated.v1"))
        defaults.set(1.0, forKey: "com.mtsk.readaloud.playback_rate")

        let backup: [BackupSettingRecord] = [
            .init(key: "tr_speechPitch", kind: .double, value: "1.5"),
            .init(key: "tr_speechRate", kind: .double, value: "0.60"),
            .init(key: "tr_speechVoiceIdentifier", kind: .string, value: "fixture-voice"),
            .init(key: "tr_speechEngine", kind: .int, value: "1"),
            .init(key: "tr_speechHTTPEndpoint", kind: .string, value: "https://speech.example.test/new")
        ]
        try MeViewModel.applyBackupSettings(backup, userDefaults: defaults, speechProfileStore: store)
        #expect(store.activeProfile.endpoint == "https://speech.example.test/new")
        #expect(store.activeProfile.synthesisOptions.pitch == 1.5)
        #expect(store.profiles.first(where: { $0.kind == .system })?.voice == "fixture-voice")
        #expect(defaults.float(forKey: "com.mtsk.readaloud.playback_rate") == Float(ListeningSpeed.nearestPreset(to: 0.60 / 0.45)))
        let firstID = store.activeProfileID
        let firstCount = store.profiles.count

        try MeViewModel.applyBackupSettings(backup, userDefaults: defaults, speechProfileStore: store)
        #expect(store.activeProfileID == firstID)
        #expect(store.profiles.count == firstCount)

        let differentEndpoint: [BackupSettingRecord] = [
            .init(key: "tr_speechEngine", kind: .int, value: "1"),
            .init(key: "tr_speechHTTPEndpoint", kind: .string, value: "https://other.example.test/speech")
        ]
        try MeViewModel.applyBackupSettings(differentEndpoint, userDefaults: defaults, speechProfileStore: store)
        #expect(store.activeProfileID != firstID)
        #expect(store.activeProfile.keychainAccount(for: "loginHeader") !=
            store.profiles.first(where: { $0.id == firstID })?.keychainAccount(for: "loginHeader"))
        #expect(store.profiles.first(where: { $0.id == firstID })?.endpoint == "https://speech.example.test/new")
    }
}
