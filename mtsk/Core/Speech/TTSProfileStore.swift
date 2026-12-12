//
//  TTSProfileStore.swift
//  mtsk
//
//  Created by Antigravity on 2026/9/18.
//

import Combine
import Foundation

@MainActor
final class TTSProfileStore: ObservableObject {
    static let shared = TTSProfileStore()

    private enum Key {
        static let profiles = "com.mtsk.tts.profiles.v2"
        static let activeProfileID = "com.mtsk.tts.active_profile_id.v2"
        static let maxCacheSize = "com.mtsk.tts.max_cache_size.v1"
        static let enablePrefetch = "com.mtsk.tts.enable_prefetch.v1"
        static let legacySystemVoice = "tr_speechVoiceIdentifier"
        static let systemVoiceMigrated = "com.mtsk.tts.system_voice_migrated.v1"
        static let legacySpeechMigrated = "com.mtsk.tts.legacy_speech_migrated.v1"
        static let readAloudPlaybackRate = "com.mtsk.readaloud.playback_rate"
        static let legacySpeechRate = "tr_speechRate"
        static let legacySpeechPitch = "tr_speechPitch"
        static let legacySpeechEngine = "tr_speechEngine"
        static let legacySpeechHTTPEndpoint = "tr_speechHTTPEndpoint"
        static let legacySpeechHTTPMethod = "tr_speechHTTPMethod"
        static let legacySpeechHTTPContentType = "tr_speechHTTPContentType"
        static let legacySpeechHTTPAuthTemplate = "tr_speechHTTPAuthTemplate"
        static let legacySpeechHTTPVoice = "tr_speechHTTPVoice"
        static let legacySpeechHTTPVoiceListCache = "tr_speechHTTPVoiceListCache"
        static let legacySpeechHTTPBodyTemplate = "tr_speechHTTPBodyTemplate"
    }

    private static let legacyCustomHTTPProfileID = UUID(uuidString: "10000000-0000-0000-0000-000000000099")!
    private static let legacyCustomHTTPExternalID = "legacy-custom-http-tts"

    private let defaults: UserDefaults
    private let session: ReadAloudSessionStore?
    private let archiveInstaller: VoicePackArchiveInstaller
    private let premiumGateProvider: @MainActor () -> PremiumGate?

    @Published var profiles: [TTSProviderProfile] {
        didSet {
            saveProfilesToDisk()
        }
    }

    @Published var activeProfileID: UUID {
        didSet {
            defaults.set(activeProfileID.uuidString, forKey: Key.activeProfileID)
            if !suppressSessionSync {
                syncActiveProfileToSession()
            }
        }
    }

    @Published var maxCacheSizeBytes: Int64 {
        didSet {
            defaults.set(maxCacheSizeBytes, forKey: Key.maxCacheSize)
            TTSAudioCache.shared.maxCacheSizeBytes = maxCacheSizeBytes
            TTSAudioCache.shared.enforceQuota(maxSizeBytes: maxCacheSizeBytes)
        }
    }

    @Published var enablePrefetch: Bool {
        didSet {
            defaults.set(enablePrefetch, forKey: Key.enablePrefetch)
        }
    }

    var activeProfile: TTSProviderProfile {
        profiles.first(where: { $0.id == activeProfileID }) ?? profiles.first ?? .defaultSystem
    }

    init(
        defaults: UserDefaults = .standard,
        session: ReadAloudSessionStore? = nil,
        archiveInstaller: VoicePackArchiveInstaller = .shared,
        premiumGateProvider: @escaping @MainActor () -> PremiumGate? = { PremiumGate.current },
        secureStore: any SecureCredentialStoring = KeychainCredentialStore.shared
    ) {
        self.defaults = defaults
        self.session = session
        self.archiveInstaller = archiveInstaller
        self.premiumGateProvider = premiumGateProvider

        var loaded: [TTSProviderProfile] = []
        if let data = defaults.data(forKey: Key.profiles),
           let decoded = try? JSONDecoder().decode([TTSProviderProfile].self, from: data),
           !decoded.isEmpty {
            loaded = decoded
            for i in 0..<loaded.count {
                if loaded[i].kind == .mimo && (loaded[i].endpoint.contains("api.mimo.mi.com") || loaded[i].endpoint.isEmpty) {
                    loaded[i].endpoint = "https://api.xiaomimimo.com/v1/chat/completions"
                }
            }
        } else {
            // Built-in presets (System default first for out-of-the-box operation)
            loaded = [
                .defaultSystem,
                .defaultMiMo,
                .defaultMiniMax,
                .defaultDoubao,
                .defaultOpenAI
            ]
        }
        if !defaults.bool(forKey: Key.systemVoiceMigrated),
           let voice = defaults.string(forKey: Key.legacySystemVoice), !voice.isEmpty,
           let index = loaded.firstIndex(where: { $0.kind == .system }),
           loaded[index].voice.isEmpty || loaded[index].voice == "zh-CN" {
            loaded[index].voice = voice
        }
        let legacyMigration = Self.migrateLegacySpeechSettingsIfNeeded(
            into: &loaded,
            defaults: defaults,
            secureStore: secureStore
        )
        Self.installOfficialProfile(into: &loaded)
        self.profiles = loaded

        if let savedIDString = defaults.string(forKey: Key.activeProfileID),
           let uuid = UUID(uuidString: savedIDString),
           loaded.contains(where: { $0.id == uuid }) {
            self.activeProfileID = uuid
        } else if let migratedHTTPID = legacyMigration.migratedHTTPProfileID,
                  defaults.integer(forKey: Key.legacySpeechEngine) == 1,
                  SpeechAccessPolicy.allowsCustomThirdPartyTTS(gate: premiumGateProvider()),
                  loaded.contains(where: { $0.id == migratedHTTPID }) {
            self.activeProfileID = migratedHTTPID
        } else {
            // Default to System voice if available, otherwise first
            let systemProfile = loaded.first(where: { $0.kind == .system })
            self.activeProfileID = systemProfile?.id ?? loaded.first?.id ?? TTSProviderProfile.defaultSystem.id
        }

        let savedQuota = defaults.object(forKey: Key.maxCacheSize) as? Int64
        let initialQuota = savedQuota ?? (1024 * 1024 * 1024) // 1 GB default
        self.maxCacheSizeBytes = initialQuota
        TTSAudioCache.shared.maxCacheSizeBytes = initialQuota

        if defaults.object(forKey: Key.enablePrefetch) != nil {
            self.enablePrefetch = defaults.bool(forKey: Key.enablePrefetch)
        } else {
            self.enablePrefetch = true
        }

        saveProfilesToDisk()
        defaults.set(true, forKey: Key.systemVoiceMigrated)
        if legacyMigration.completed {
            defaults.set(true, forKey: Key.legacySpeechMigrated)
        }
        if let migratedRate = legacyMigration.migratedPlaybackRate,
           session != nil || defaults === UserDefaults.standard {
            let targetSession = session ?? .shared
            if abs(targetSession.playbackRate - 1.0) < 0.001 {
                targetSession.playbackRate = migratedRate
            }
        }
        syncActiveProfileToSession()
    }

    private struct LegacySpeechMigrationOutcome {
        var migratedHTTPProfileID: UUID?
        var migratedPlaybackRate: Float?
        var completed: Bool
    }

    /// 一次性迁移旧版 `tr_speech*` 语速、音调与自定义 HTTP TTS 配置（含 Keychain 鉴权凭据），
    /// 保留原有 Keychain / UserDefaults 键值不做破坏性删除，防止老用户配置或凭据丢失。
    private static func migrateLegacySpeechSettingsIfNeeded(
        into profiles: inout [TTSProviderProfile],
        defaults: UserDefaults,
        secureStore: any SecureCredentialStoring
    ) -> LegacySpeechMigrationOutcome {
        guard !defaults.bool(forKey: Key.legacySpeechMigrated) else {
            return LegacySpeechMigrationOutcome(migratedHTTPProfileID: nil, migratedPlaybackRate: nil, completed: false)
        }

        // 1. 触发旧版明文 tr_speechHTTPAuthToken -> Keychain 迁移并读取凭据（仅驻留内存，不写入 UserDefaults）。
        let legacyAuthToken = SensitiveCredentialMigration.loadSpeechHTTPAuthToken(
            defaults: defaults,
            secureStore: secureStore
        )

        // 2. 迁移旧版系统音调 tr_speechPitch (0.5...2.0) -> 系统语音 profile.synthesisOptions.pitch。
        var migratedPitch: Double = 1.0
        if let rawPitch = defaults.object(forKey: Key.legacySpeechPitch) as? Double, rawPitch.isFinite {
            let clampedPitch = min(max(rawPitch, 0.5), 2.0)
            migratedPitch = clampedPitch
            if abs(clampedPitch - 1.0) > 0.005,
               let systemIndex = profiles.firstIndex(where: { $0.kind == .system }),
               profiles[systemIndex].synthesisOptions.pitch == nil {
                profiles[systemIndex].synthesisOptions.pitch = clampedPitch
            }
        }

        // 3. 迁移旧版系统语速 tr_speechRate (0.25...0.65，默认 0.45) -> 新版听书播放倍速档位。
        var migratedPlaybackRate: Float?
        if defaults.object(forKey: Key.readAloudPlaybackRate) == nil,
           let rawRate = defaults.object(forKey: Key.legacySpeechRate) as? Double,
           rawRate.isFinite,
           abs(rawRate - 0.45) > 0.005 {
            let multiplier = min(max(rawRate / 0.45, 0.5), 2.0)
            let presetRate = Float(ListeningSpeed.nearestPreset(to: multiplier))
            defaults.set(presetRate, forKey: Key.readAloudPlaybackRate)
            migratedPlaybackRate = presetRate
        }

        // 4. 迁移旧版自定义 HTTP TTS（endpoint / method / contentType / bodyTemplate / authTemplate + Keychain Token）。
        let endpoint = (defaults.string(forKey: Key.legacySpeechHTTPEndpoint) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty else {
            return LegacySpeechMigrationOutcome(
                migratedHTTPProfileID: nil,
                migratedPlaybackRate: migratedPlaybackRate,
                completed: true
            )
        }

        if let existing = profiles.first(where: {
            $0.id == legacyCustomHTTPProfileID || $0.voicePackConfig?.externalID == legacyCustomHTTPExternalID
        }) {
            return LegacySpeechMigrationOutcome(
                migratedHTTPProfileID: existing.id,
                migratedPlaybackRate: migratedPlaybackRate,
                completed: true
            )
        }

        let methodRaw = (defaults.string(forKey: Key.legacySpeechHTTPMethod) ?? CustomTTSHTTPMethod.post.rawValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let isGet = (methodRaw == CustomTTSHTTPMethod.get.rawValue)
        let contentType = (defaults.string(forKey: Key.legacySpeechHTTPContentType) ?? CustomTTSEnginePreset.genericJSON.contentType)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let authTemplate = defaults.string(forKey: Key.legacySpeechHTTPAuthTemplate) ?? ""
        let voice = (defaults.string(forKey: Key.legacySpeechHTTPVoice) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBodyTemplate = defaults.string(forKey: Key.legacySpeechHTTPBodyTemplate) ?? ""
        let bodyTemplate = rawBodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? CustomTTSEnginePreset.genericJSON.bodyTemplate
            : rawBodyTemplate

        let cachedVoices: [TTSVoiceOption] = {
            guard let cache = defaults.string(forKey: Key.legacySpeechHTTPVoiceListCache),
                  let data = cache.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([CustomTTSVoice].self, from: data) else {
                return []
            }
            return decoded.map { TTSVoiceOption(id: $0.id, name: $0.name) }
        }()

        let secretHeaders = buildLegacyAuthHeaders(template: authTemplate, token: legacyAuthToken)
        let ruleHeaderJSON: String? = {
            guard !isGet, !contentType.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: ["Content-Type": contentType], options: [.sortedKeys]) else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        }()

        let ruleURL = buildMigratedLegadoHTTPURL(
            endpoint: endpoint,
            isGet: isGet,
            contentType: contentType,
            voice: voice,
            bodyTemplate: bodyTemplate,
            pitch: migratedPitch
        )
        let httpRule = LegadoHTTPTTSRule(
            id: 1000000099,
            name: String(localized: "旧版自定义 HTTP 语音"),
            url: ruleURL,
            header: ruleHeaderJSON
        )
        let voicePackConfig = TTSVoicePackConfig(
            origin: .legadoHTTPTTS,
            externalID: legacyCustomHTTPExternalID,
            packageName: String(localized: "旧版配置迁移"),
            httpRule: httpRule,
            availableVoices: cachedVoices
        )
        let migratedProfile = TTSProviderProfile(
            id: legacyCustomHTTPProfileID,
            name: String(localized: "旧版自定义 HTTP 语音"),
            kind: .httpTTS,
            endpoint: endpoint,
            voice: voice,
            synthesisOptions: TTSSynthesisOptions(speed: 1.0, pitch: migratedPitch, format: .mp3),
            voicePackConfig: voicePackConfig
        )

        // 鉴权头仅写入新 profile 的 Keychain（loginHeader），绝不落盘到 UserDefaults JSON。
        // 若 Keychain 写入失败，不标记迁移完成，待下次启动重试，避免丢凭据。
        if !secretHeaders.isEmpty {
            guard let data = try? JSONSerialization.data(withJSONObject: secretHeaders, options: [.sortedKeys]),
                  let json = String(data: data, encoding: .utf8),
                  migratedProfile.saveCredential(json, for: "loginHeader", to: secureStore) else {
                return LegacySpeechMigrationOutcome(
                    migratedHTTPProfileID: nil,
                    migratedPlaybackRate: migratedPlaybackRate,
                    completed: false
                )
            }
        }

        profiles.append(migratedProfile)
        return LegacySpeechMigrationOutcome(
            migratedHTTPProfileID: migratedProfile.id,
            migratedPlaybackRate: migratedPlaybackRate,
            completed: true
        )
    }

    private static func buildLegacyAuthHeaders(template: String, token: String) -> [String: String] {
        var headers: [String: String] = [:]
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        for line in template.components(separatedBy: .newlines) {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty else { continue }
            if trimmedLine.contains("{{token}}"), trimmedToken.isEmpty {
                continue
            }
            let resolved = trimmedLine.replacingOccurrences(of: "{{token}}", with: trimmedToken)
            guard let separator = resolved.firstIndex(of: ":") else { continue }
            let name = String(resolved[..<separator]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(resolved[resolved.index(after: separator)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !value.isEmpty else { continue }
            headers[name] = value
        }
        if headers.isEmpty, !trimmedToken.isEmpty {
            headers["Authorization"] = "Bearer \(trimmedToken)"
        }
        return headers
    }

    private static func buildMigratedLegadoHTTPURL(
        endpoint: String,
        isGet: Bool,
        contentType: String,
        voice: String,
        bodyTemplate: String,
        pitch: Double
    ) -> String {
        let endpointLiteral = jsonStringLiteral(endpoint)
        let voiceLiteral = jsonStringLiteral(voice)
        let pitchLiteral = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), pitch)
        let commonHeader = """
        @js:
        var endpoint = \(endpointLiteral);
        var voice = \(voiceLiteral);
        var rate = Math.min(0.65, Math.max(0.25, 0.45 * (speakSpeed / 10)));
        var pitch = \(pitchLiteral);
        var ratePercent = Math.trunc((rate - 0.45) * 200);
        var pitchPercent = Math.trunc((pitch - 1.0) * 100);
        function fill(tpl, textVal, voiceVal) {
          return tpl.split("{{text}}").join(textVal)
            .split("{{rate}}").join(String(rate))
            .split("{{pitch}}").join(String(pitch))
            .split("{{ratePercent}}").join(String(ratePercent))
            .split("{{pitchPercent}}").join(String(pitchPercent))
            .split("{{voice}}").join(voiceVal);
        }
        var url = fill(endpoint, encodeURIComponent(String(speakText)), encodeURIComponent(voice));
        """

        if isGet {
            if endpoint.contains("{{text}}") {
                return "\(commonHeader)\nurl;"
            }
            return """
            \(commonHeader)
            var sep = url.indexOf("?") >= 0 ? "&" : "?";
            url = url + sep + "text=" + encodeURIComponent(String(speakText)) + "&rate=" + encodeURIComponent(String(rate)) + "&pitch=" + encodeURIComponent(String(pitch)) + (voice ? "&voice=" + encodeURIComponent(voice) : "");
            url;
            """
        }

        let bodyLiteral = jsonStringLiteral(bodyTemplate)
        let useXML = contentType.lowercased().contains("xml")
        return """
        \(commonHeader)
        function escXml(s) {
          return String(s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/'/g,"&apos;");
        }
        function escJson(s) {
          var j = JSON.stringify(String(s));
          return j.slice(1, j.length - 1);
        }
        var rawBody = \(bodyLiteral);
        var useXml = \(useXML ? "true" : "false");
        var body = fill(rawBody, useXml ? escXml(speakText) : escJson(speakText), useXml ? escXml(voice) : escJson(voice));
        url + "," + JSON.stringify({ method: "POST", body: body });
        """
    }

    private static func jsonStringLiteral(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value),
              let encoded = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return encoded
    }

    private static func installOfficialProfile(into profiles: inout [TTSProviderProfile]) {
        var official = OfficialTTSConfig.profile
        if let existing = profiles.first(where: { $0.isOfficial }) {
            official.voice = existing.voice
            official.synthesisOptions.speed = existing.synthesisOptions.speed
        }
        profiles.removeAll { $0.isOfficial }
        profiles.insert(official, at: min(1, profiles.count))
    }

    func selectProfile(_ profile: TTSProviderProfile) {
        if profile.accessTier == .customThirdParty,
           !SpeechAccessPolicy.allowsCustomThirdPartyTTS(gate: premiumGateProvider()) {
            return
        }
        activeProfileID = profile.id
    }

    func selectProfileValidated(_ profile: TTSProviderProfile) throws {
        if profile.accessTier == .customThirdParty {
            try SpeechAccessPolicy.requireCustomThirdPartyTTS(gate: premiumGateProvider())
        }
        activeProfileID = profile.id
    }

    /// 失去 Pro 权益后若当前使用的是第三方语音或语音包，自动回退到 iOS 系统语音（不删除已保存的配置与凭据）。
    @discardableResult
    func revertLockedProfileAfterDowngrade() -> Bool {
        guard activeProfile.accessTier == .customThirdParty,
              !SpeechAccessPolicy.allowsCustomThirdPartyTTS(gate: premiumGateProvider()) else {
            return false
        }
        let fallback = SpeechAccessPolicy.systemFallbackProfile(in: profiles)
        activeProfileID = fallback.id
        return true
    }

    func selectKind(_ kind: TTSProviderKind) {
        if kind != .system,
           !SpeechAccessPolicy.allowsCustomThirdPartyTTS(gate: premiumGateProvider()) {
            return
        }
        if let existing = profiles.first(where: { $0.kind == kind && $0.isBuiltInPreset }) {
            selectProfile(existing)
        } else {
            let newProfile: TTSProviderProfile
            switch kind {
            case .mimo:
                newProfile = .defaultMiMo
            case .system:
                newProfile = .defaultSystem
            case .minimax:
                newProfile = .defaultMiniMax
            case .doubao:
                newProfile = .defaultDoubao
            case .openAICompatible, _:
                newProfile = .defaultOpenAI
            }
            saveProfile(newProfile)
            selectProfile(newProfile)
        }
    }

    var importedVoicePacks: [TTSProviderProfile] {
        profiles.filter(\.isImportedVoicePack)
    }

    struct VoicePackImportApplyResult: Equatable, Sendable {
        let added: Int
        let updated: Int
        let activeUpdated: Bool
        let firstImportedProfile: TTSProviderProfile?
    }

    func previewVoicePackImport(_ candidates: [VoicePackImportCandidate]) -> [VoicePackImportPreviewItem] {
        VoicePackImportParser.makePreview(candidates: candidates, existingProfiles: profiles)
    }

    @discardableResult
    func applyVoicePackImport(
        _ items: [VoicePackImportPreviewItem],
        selectedIDs: Set<String>
    ) -> VoicePackImportApplyResult {
        guard SpeechAccessPolicy.allowsCustomThirdPartyTTS(gate: premiumGateProvider()) else {
            return VoicePackImportApplyResult(added: 0, updated: 0, activeUpdated: false, firstImportedProfile: nil)
        }
        let chosen = items.filter { selectedIDs.contains($0.id) }
        guard !chosen.isEmpty else {
            return VoicePackImportApplyResult(added: 0, updated: 0, activeUpdated: false, firstImportedProfile: nil)
        }

        suppressSessionSync = true
        var added = 0
        var updated = 0
        var activeUpdated = false
        var firstImported: TTSProviderProfile?

        for item in chosen {
            var incoming = item.candidate.profile
            if let existingID = item.matchedLocalProfileID,
               let idx = profiles.firstIndex(where: { $0.id == existingID }) {
                let existing = profiles[idx]
                incoming.id = existing.id
                // Preserve user-picked voice when incoming package has empty default voice.
                if incoming.voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !existing.voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    incoming.voice = existing.voice
                }
                profiles[idx] = incoming
                updated += 1
                if existing.id == activeProfileID {
                    activeUpdated = true
                }
                if firstImported == nil { firstImported = incoming }
            } else {
                profiles.append(incoming)
                added += 1
                if firstImported == nil { firstImported = incoming }
            }
        }

        suppressSessionSync = false
        if activeUpdated {
            syncActiveProfileToSession(forceReconfigure: true)
        }

        return VoicePackImportApplyResult(
            added: added,
            updated: updated,
            activeUpdated: activeUpdated,
            firstImportedProfile: firstImported
        )
    }

    func updateVoicePackProfile(_ profile: TTSProviderProfile) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        if profile.id == activeProfileID {
            syncActiveProfileToSession(forceReconfigure: true)
        }
    }

    func updateActiveVoice(_ voice: String) {
        var profile = activeProfile
        profile.voice = voice
        saveProfile(profile)
    }

    var systemVoiceIdentifier: String {
        let voice = profiles.first(where: { $0.kind == .system })?.voice ?? ""
        return voice == "zh-CN" ? "" : voice
    }

    /// The reader settings and player edit the same profile. Editing a system
    /// voice must not switch an active cloud provider behind the user's back.
    func updateSystemVoice(_ identifier: String) {
        var profile = profiles.first(where: { $0.kind == .system }) ?? .defaultSystem
        profile.voice = identifier.isEmpty ? "zh-CN" : identifier
        saveProfile(profile)
    }

    func saveProfile(_ profile: TTSProviderProfile) {
        if profile.kind == .system {
            defaults.set(profile.voice == "zh-CN" ? "" : profile.voice, forKey: Key.legacySystemVoice)
        }
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        if profile.id == activeProfileID, !suppressSessionSync {
            syncActiveProfileToSession()
        }
    }

    func deleteProfile(_ profile: TTSProviderProfile) {
        // 官方听书模型随包提供，不能删除，否则下次启动又会被装回去。
        guard !profile.isOfficial else { return }
        profile.deleteCredentials()
        if let offlinePack = profile.voicePackConfig?.offlinePack {
            NotificationCenter.default.post(
                name: Self.didDeleteOfflineVoicePackNotification,
                object: self,
                userInfo: ["directoryName": offlinePack.directoryName]
            )
            archiveInstaller.removeInstalledPack(directoryName: offlinePack.directoryName)
        }
        profiles.removeAll(where: { $0.id == profile.id })
        if activeProfileID == profile.id {
            activeProfileID = profiles.first?.id ?? TTSProviderProfile.defaultSystem.id
        }
    }

    nonisolated static let didDeleteOfflineVoicePackNotification = Notification.Name("com.mantou.mtsk.didDeleteOfflineVoicePack")

    func syncActiveProfileToSession(forceReconfigure: Bool = false) {
        (session ?? .shared).switchProfile(activeProfile, forceReconfigure: forceReconfigure)
    }

    // MARK: - Atomic Settings Commit (Hardening-4)

    /// 批量更新期间抑制 didSet 的逐次 session 同步，提交结束只同步一次。
    private var suppressSessionSync = false

    /// 设置页草稿（按 Provider 隔离凭据，见 TTSConfigSettingsView）。
    struct SettingsDraft: Sendable {
        var kind: TTSProviderKind
        var endpoint: String
        var model: String
        var voice: String
        /// key: credential id（见 kind.defaultCredentialSchema），value: 明文（仅内存，保存时写 Keychain）
        var credentials: [String: String]
    }

    /// 设置提交失败（硬化-5）：凭据持久化失败必须可见，不得静默切换配置。
    enum SettingsCommitError: Error, LocalizedError {
        case credentialWriteFailed(kind: TTSProviderKind, credentialID: String)

        var errorDescription: String? {
            switch self {
            case .credentialWriteFailed(let kind, let credentialID):
                return "“\(credentialID)”保存失败（\(kind.displayName)），配置未切换，请重试"
            }
        }
    }

    /// 原子提交设置草稿：先写全部凭据（任一失败即抛错、不动任何配置），
    /// 再更新 profile 并切换 active，全程只同步 Session 一次且带 force。
    /// force 语义：设置页保存即“配置版本变化”，同 id 同 voice 也废弃旧请求重播。
    func commitSettingsDraft(
        _ draft: SettingsDraft,
        secureStore: any SecureCredentialStoring = KeychainCredentialStore.shared
    ) throws {
        if draft.kind != .system {
            try SpeechAccessPolicy.requireCustomThirdPartyTTS(gate: premiumGateProvider())
        }
        // 1. 解析目标 profile（只读，不落盘不建项）
        let targetID: UUID
        let isNewKind: Bool
        if let existing = profiles.first(where: { $0.kind == draft.kind && $0.isBuiltInPreset }) {
            targetID = existing.id
            isNewKind = false
        } else {
            targetID = UUID()
            isNewKind = true
        }

        // 2. 先写凭据：只写本 kind schema 声明的 id；空值表示删除本 kind 自己的 Key，
        // 绝不触碰其它 kind 的 Keychain 项（审计 P0：防串用/误删）。
        // 任一失败直接抛：profile/actice 都还没动，旧配置完整保留。
        let schemaIDs = Set(draft.kind.defaultCredentialSchema.map(\.id))
        for (credID, value) in draft.credentials where schemaIDs.contains(credID) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let account = "tts.profile.\(targetID.uuidString).\(credID)"
            let ok: Bool
            if trimmed.isEmpty {
                ok = secureStore.remove(account: account)
            } else {
                ok = secureStore.save(
                    trimmed,
                    for: account,
                    accessibility: .afterFirstUnlockThisDeviceOnly
                )
            }
            guard ok else {
                throw SettingsCommitError.credentialWriteFailed(kind: draft.kind, credentialID: credID)
            }
        }

        // 3. 凭据全部落盘成功后，再改 profile 并切换（抑制中间同步，最后 force 同步一次）
        suppressSessionSync = true
        defer {
            suppressSessionSync = false
            syncActiveProfileToSession(forceReconfigure: true)
        }
        if isNewKind {
            let preset: TTSProviderProfile
            switch draft.kind {
            case .mimo: preset = .defaultMiMo
            case .system: preset = .defaultSystem
            case .minimax: preset = .defaultMiniMax
            case .doubao: preset = .defaultDoubao
            case .openAICompatible, _: preset = .defaultOpenAI
            }
            var fresh = preset
            fresh.id = targetID
            fresh.endpoint = draft.endpoint
            fresh.model = draft.model
            fresh.voice = draft.voice
            profiles.append(fresh)
        } else if let idx = profiles.firstIndex(where: { $0.id == targetID }) {
            profiles[idx].endpoint = draft.endpoint
            profiles[idx].model = draft.model
            profiles[idx].voice = draft.voice
        }
        if draft.kind == .system {
            defaults.set(draft.voice == "zh-CN" ? "" : draft.voice, forKey: Key.legacySystemVoice)
        }
        activeProfileID = targetID
    }

    private func saveProfilesToDisk() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Key.profiles)
        }
    }
}
