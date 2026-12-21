import Foundation
import UniformTypeIdentifiers

enum SourceImportFileTypes {
    /// Keep both source pickers consistent. Data/text remain available for legacy source formats.
    static var contentTypes: [UTType] {
        var types: [UTType] = [.json, .javaScript, .plainText, .data]
        if let xbs = UTType(filenameExtension: "xbs") { types.append(xbs) }
        return types
    }
}

/// Classifies external file opens before they enter the source, publication, backup, layout preset or appearance importer.
/// Content validation remains the responsibility of the selected importer.
enum ExternalFileImportKind: Equatable, Sendable {
    case source
    case publication
    case appearance
    /// `.mtsktheme`：App 界面主题包。
    case appTheme
    /// 朗读语音包 JSON（Legado HttpTTS 或 `mtsk-voicepack`）。
    case voicePack
    /// `.mtskconfig`：配置管理导出的功能开关配置文件。
    case configuration
    /// `.mtskbackup` 或包含备份结构的 `.json` 备份文件。
    case backup
    /// `.hjmy-layout.json` 或包含 `format: "hjmy.reader-layout"` 的排版方案 JSON。
    case layoutPreset

    /// Fast extension-only check for main-thread URL intake so large files are not read synchronously on the main thread.
    static func canAcceptFileURL(_ fileURL: URL) -> Bool {
        guard fileURL.isFileURL else { return false }
        if fileURL.lastPathComponent.lowercased().hasSuffix(ReaderLayoutPresetTransferFile.fileExtensionSuffix) {
            return true
        }
        switch fileURL.pathExtension.lowercased() {
        case LocalBackupArchiveFormat.fileExtension, "mtskbackup", ConfigTransferPackage.fileExtension, "json", "js", "xbs",
             "pdf", "epub", "txt",
             "ttf", "otf", "ttc", "xms",
             ThemePackage.fileExtension,
             VoicePackArchiveInstaller.fileExtension,
             "zip", "tar", "tbz", "tbz2", "tgz", "txz", "bz2", "gz", "xz":
            return true
        default:
            return false
        }
    }

    init?(fileURL: URL) {
        guard fileURL.isFileURL else { return nil }
        if fileURL.lastPathComponent.lowercased().hasSuffix(ReaderLayoutPresetTransferFile.fileExtensionSuffix) {
            self = .layoutPreset
            return
        }
        switch fileURL.pathExtension.lowercased() {
        case LocalBackupArchiveFormat.fileExtension, "mtskbackup":
            self = .backup
        // xbs：香色书源包（官方 App 声明的 `xsreader.config.xbs`，我们导入同一个类型，微信、隔空投送、文件里可直接用本 App 打开）。
        // 单独的排版方案 JSON、备份 JSON、theme.json（AI 生成的界面主题）、语音包 JSON 均按顶层结构和书源区分开。
        case "json":
            if let inspection = ExternalJSONStructureInspector.inspect(at: fileURL) {
                if inspection.looksLikeLayoutPreset {
                    self = .layoutPreset
                } else if inspection.looksLikeBackup {
                    self = .backup
                } else if inspection.mayBeThemeManifest,
                          ThemePackage.looksLikeThemeManifest(at: fileURL) {
                    self = .appTheme
                } else if inspection.mayBeVoicePack,
                          VoicePackImportParser.looksLikeVoicePackJSON(at: fileURL) {
                    self = .voicePack
                } else {
                    self = .source
                }
            } else {
                self = .source
            }
        case "js", "xbs": self = .source
        case "pdf", "epub", "txt": self = .publication
        case "ttf", "otf", "ttc", "xms": self = .appearance
        case ThemePackage.fileExtension: self = .appTheme
        case VoicePackArchiveInstaller.fileExtension: self = .voicePack
        case ConfigTransferPackage.fileExtension: self = .configuration
        case "zip":
            if VoicePackArchiveInstaller.looksLikeOfflineVoicePackArchive(at: fileURL) {
                self = .voicePack
            } else if LocalBackupArchiveFormat.looksLikeLocalBookArchiveZip(at: fileURL) {
                self = .backup
            } else {
                return nil
            }
        case "tar", "tbz", "tbz2", "tgz", "txz", "bz2", "gz", "xz":
            guard VoicePackArchiveInstaller.looksLikeOfflineVoicePackArchive(at: fileURL) else {
                return nil
            }
            self = .voicePack
        default: return nil
        }
    }
}

/// Bounded, UTF-8-safe streaming top-level JSON structure inspector.
///
/// Scans raw UTF-8 bytes in fixed chunks without allocating nested arrays/objects,
/// avoiding both mid-character UTF-8 truncation bugs and missing trailing keys
/// (such as `"version"` after a large sorted `"sources"` array).
enum ExternalJSONStructureInspector {
    enum RootKind: Equatable, Sendable {
        case object
        case array
        case other
    }

    struct Inspection: Equatable, Sendable {
        let rootKind: RootKind
        let matchedKeys: Set<String>
        let formatValue: String?

        var looksLikeLayoutPreset: Bool {
            rootKind == .object && formatValue == ReaderLayoutPresetTransferFile.formatIdentifier
        }

        var looksLikeBackup: Bool {
            rootKind == .object
                && matchedKeys.contains("version")
                && matchedKeys.contains("exportedAt")
                && !matchedKeys.isDisjoint(with: ExternalJSONStructureInspector.backupPayloadKeys)
        }

        var mayBeThemeManifest: Bool {
            rootKind == .object
                && ExternalJSONStructureInspector.themeManifestRequiredKeys.isSubset(of: matchedKeys)
        }

        var mayBeVoicePack: Bool {
            if rootKind == .array {
                return true
            }
            guard rootKind == .object else { return false }
            let isEnvelope = matchedKeys.contains("format") && matchedKeys.contains("profiles")
            let isLegadoTTS = matchedKeys.contains("name") && matchedKeys.contains("url")
            return isEnvelope || isLegadoTTS
        }
    }

    fileprivate static let backupPayloadKeys: Set<String> = [
        "sources",
        "readingProgress",
        "settings",
        "bookData",
        "category",
        "localBookAnnotations",
        "localBookBookmarks",
        "searchHistory"
    ]

    fileprivate static let themeManifestRequiredKeys: Set<String> = [
        "schemaVersion",
        "id",
        "name",
        "base"
    ]

    fileprivate static let trackedKeys: Set<String> = backupPayloadKeys
        .union(themeManifestRequiredKeys)
        .union(["version", "exportedAt", "format", "profiles", "url"])

    private static let maxTrackedKeyUTF8Length = trackedKeys.map(\.utf8.count).max() ?? 20
    private static let readChunkSize = 64 * 1024

    static func inspect(
        at url: URL,
        maximumBytes: Int = BackupConstants.maxDataBytes
    ) -> Inspection? {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        var coordinatorError: NSError?
        var inspection: Inspection?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            inspection = inspectCoordinatedFile(at: coordinatedURL, maximumBytes: maximumBytes)
        }
        if coordinatorError != nil {
            return nil
        }
        return inspection
    }

    static func inspect(
        data: Data,
        maximumBytes: Int = BackupConstants.maxDataBytes
    ) -> Inspection? {
        guard !data.isEmpty, maximumBytes > 0 else { return nil }
        let bounded = data.prefix(maximumBytes)
        var scanner = StreamingScanner()
        bounded.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            scanner.feed(bytes)
        }
        return scanner.result
    }

    private static func inspectCoordinatedFile(at url: URL, maximumBytes: Int) -> Inspection? {
        guard maximumBytes > 0,
              let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }

        var scanner = StreamingScanner()
        var totalBytesRead = 0
        var didReadAnyBytes = false

        while totalBytesRead < maximumBytes, !scanner.isFinished {
            let remaining = maximumBytes - totalBytesRead
            guard let chunk = try? handle.read(upToCount: min(readChunkSize, remaining)),
                  !chunk.isEmpty else {
                break
            }
            didReadAnyBytes = true
            totalBytesRead += chunk.count
            chunk.withUnsafeBytes { rawBuffer in
                let bytes = rawBuffer.bindMemory(to: UInt8.self)
                scanner.feed(bytes)
            }
        }

        return didReadAnyBytes ? scanner.result : nil
    }

    private struct StreamingScanner {
        private enum Phase {
            case beforeRoot
            case expectKeyOrEnd
            case readingKey
            case expectColon
            case expectValue
            case readingCapturedStringValue
            case skippingTopLevelString
            case skippingPrimitiveValue
            case skippingNestedContainer
            case expectCommaOrEnd
            case finished
        }

        private static let maxCapturedBytes = 128

        private var phase: Phase = .beforeRoot
        /// 0: initial, 1: saw 0xEF, 2: saw 0xEF 0xBB, 3: BOM handling complete.
        private var bomState: UInt8 = 0

        private var rootKind: RootKind = .other
        private var matchedKeys: Set<String> = []
        private var formatValue: String?

        private var currentKey: String?
        private var shouldCaptureStringValue = false
        private var captureBytes: [UInt8] = []
        private var captureOverflow = false
        private var captureHasEscape = false
        private var escaped = false
        private var nestedDepth = 0
        private var inNestedString = false

        var isFinished: Bool { phase == .finished }

        var result: Inspection {
            Inspection(rootKind: rootKind, matchedKeys: matchedKeys, formatValue: formatValue)
        }

        mutating func feed(_ bytes: UnsafeBufferPointer<UInt8>) {
            for byte in bytes {
                if phase == .finished { return }
                consume(byte)
            }
        }

        private mutating func consume(_ byte: UInt8) {
            if bomState < 3 {
                switch bomState {
                case 0:
                    if byte == 0xEF {
                        bomState = 1
                        return
                    }
                    bomState = 3
                case 1:
                    if byte == 0xBB {
                        bomState = 2
                        return
                    }
                    phase = .finished
                    return
                case 2:
                    if byte == 0xBF {
                        bomState = 3
                        return
                    }
                    phase = .finished
                    return
                default:
                    bomState = 3
                }
            }

            switch phase {
            case .beforeRoot:
                if Self.isWhitespace(byte) { return }
                if byte == 0x7B { // '{'
                    rootKind = .object
                    phase = .expectKeyOrEnd
                } else if byte == 0x5B { // '['
                    rootKind = .array
                    phase = .finished
                } else {
                    rootKind = .other
                    phase = .finished
                }

            case .expectKeyOrEnd:
                if Self.isWhitespace(byte) { return }
                if byte == 0x7D { // '}'
                    phase = .finished
                } else if byte == 0x22 { // '"'
                    captureBytes.removeAll(keepingCapacity: true)
                    captureOverflow = false
                    captureHasEscape = false
                    escaped = false
                    currentKey = nil
                    shouldCaptureStringValue = false
                    phase = .readingKey
                } else {
                    phase = .finished
                }

            case .readingKey:
                if escaped {
                    escaped = false
                    appendCapturedByte(byte)
                } else if byte == 0x5C { // '\\'
                    escaped = true
                    captureHasEscape = true
                    appendCapturedByte(byte)
                } else if byte == 0x22 { // '"'
                    if !captureOverflow,
                       captureHasEscape || captureBytes.count <= ExternalJSONStructureInspector.maxTrackedKeyUTF8Length,
                       let key = Self.decodeCapturedString(bytes: captureBytes, hasEscape: captureHasEscape),
                       ExternalJSONStructureInspector.trackedKeys.contains(key) {
                        matchedKeys.insert(key)
                        currentKey = key
                        shouldCaptureStringValue = (key == "format")
                    }
                    phase = .expectColon
                } else {
                    appendCapturedByte(byte)
                }

            case .expectColon:
                if Self.isWhitespace(byte) { return }
                if byte == 0x3A { // ':'
                    if !shouldCaptureStringValue && result.looksLikeBackup {
                        phase = .finished
                        return
                    }
                    phase = .expectValue
                } else {
                    phase = .finished
                }

            case .expectValue:
                if Self.isWhitespace(byte) { return }
                if byte == 0x22 { // '"'
                    if shouldCaptureStringValue {
                        captureBytes.removeAll(keepingCapacity: true)
                        captureOverflow = false
                        captureHasEscape = false
                        escaped = false
                        phase = .readingCapturedStringValue
                    } else {
                        escaped = false
                        phase = .skippingTopLevelString
                    }
                } else if byte == 0x7B || byte == 0x5B { // '{' or '['
                    nestedDepth = 1
                    inNestedString = false
                    escaped = false
                    phase = .skippingNestedContainer
                } else if byte == 0x7D || byte == 0x2C { // '}' or ','
                    phase = .finished
                } else {
                    phase = .skippingPrimitiveValue
                }

            case .readingCapturedStringValue:
                if escaped {
                    escaped = false
                    appendCapturedByte(byte)
                } else if byte == 0x5C { // '\\'
                    escaped = true
                    captureHasEscape = true
                    appendCapturedByte(byte)
                } else if byte == 0x22 { // '"'
                    if !captureOverflow,
                       currentKey == "format",
                       let value = Self.decodeCapturedString(bytes: captureBytes, hasEscape: captureHasEscape) {
                        formatValue = value
                        if result.looksLikeLayoutPreset {
                            phase = .finished
                            return
                        }
                    }
                    phase = .expectCommaOrEnd
                } else {
                    appendCapturedByte(byte)
                }

            case .skippingTopLevelString:
                if escaped {
                    escaped = false
                } else if byte == 0x5C { // '\\'
                    escaped = true
                } else if byte == 0x22 { // '"'
                    phase = .expectCommaOrEnd
                }

            case .skippingPrimitiveValue:
                if Self.isWhitespace(byte) {
                    phase = .expectCommaOrEnd
                } else if byte == 0x2C { // ','
                    phase = .expectKeyOrEnd
                } else if byte == 0x7D { // '}'
                    phase = .finished
                }

            case .skippingNestedContainer:
                if inNestedString {
                    if escaped {
                        escaped = false
                    } else if byte == 0x5C { // '\\'
                        escaped = true
                    } else if byte == 0x22 { // '"'
                        inNestedString = false
                    }
                } else {
                    if byte == 0x22 { // '"'
                        inNestedString = true
                        escaped = false
                    } else if byte == 0x7B || byte == 0x5B { // '{' or '['
                        nestedDepth += 1
                    } else if byte == 0x7D || byte == 0x5D { // '}' or ']'
                        nestedDepth -= 1
                        if nestedDepth == 0 {
                            phase = .expectCommaOrEnd
                        }
                    }
                }

            case .expectCommaOrEnd:
                if Self.isWhitespace(byte) { return }
                if byte == 0x2C { // ','
                    phase = .expectKeyOrEnd
                } else if byte == 0x7D { // '}'
                    phase = .finished
                } else {
                    phase = .finished
                }

            case .finished:
                return
            }
        }

        private mutating func appendCapturedByte(_ byte: UInt8) {
            guard !captureOverflow else { return }
            if captureBytes.count >= Self.maxCapturedBytes {
                captureOverflow = true
                return
            }
            captureBytes.append(byte)
        }

        private static func isWhitespace(_ byte: UInt8) -> Bool {
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
        }

        private static func decodeCapturedString(bytes: [UInt8], hasEscape: Bool) -> String? {
            if !hasEscape {
                return String(bytes: bytes, encoding: .utf8)
            }
            var wrapped = Data(capacity: bytes.count + 2)
            wrapped.append(0x22)
            wrapped.append(contentsOf: bytes)
            wrapped.append(0x22)
            return try? JSONDecoder().decode(String.self, from: wrapped)
        }
    }
}
