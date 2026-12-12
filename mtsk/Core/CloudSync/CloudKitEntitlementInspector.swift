import Foundation

enum ObjCExceptionBridge {
    static func execute(_ block: () -> Void) throws {
        try MTSKObjCExceptionGuard.execute(block)
    }
}

enum CloudKitAvailability: Equatable, Sendable {
    case available(containerIdentifier: String)
    case unknown(fallbackContainerIdentifier: String)
    case unavailable(reason: String)
}

enum CloudKitEntitlementInspector {
    static let missingEntitlementMessage = String(
        localized: "当前安装签名未包含 iCloud（CloudKit）同步权限，无法开启多设备实时同步。请使用具备 iCloud 权限的签名版本，或改用 WebDAV / 本地备份。"
    )

    private static let icloudServicesKey = "com.apple.developer.icloud-services"
    private static let icloudContainersKey = "com.apple.developer.icloud-container-identifiers"

    private static let fatMagic: UInt32 = 0xcafe_babe
    private static let fatMagic64: UInt32 = 0xcafe_babf
    private static let mhMagic64: UInt32 = 0xfeed_facf
    private static let lcSegment64: UInt32 = 0x19
    private static let lcCodeSignature: UInt32 = 0x1d
    private static let csMagicEmbeddedSignature: UInt32 = 0xfade_0cc0
    private static let csMagicEmbeddedEntitlements: UInt32 = 0xfade_7171
    private static let csMagicEmbeddedDEREntitlements: UInt32 = 0xfade_7172

    private static let maxFatArchCount = 32
    private static let maxLoadCommandsSize = 4 * 1024 * 1024
    private static let maxEntitlementsBlobSize = 1 * 1024 * 1024
    private static let maxCodeSignBlobCount = 256
    private static let maxSectionCount = 1024

    enum MachOEntitlementResult {
        case plist([String: Any])
        case derOnly
        case signedWithoutEntitlements
        case unsigned
        case unreadable
    }

    static func resolveCurrentProcess(
        preferredContainer: String = ICloudBackupStore.containerIdentifier,
        bundle: Bundle = .main
    ) -> CloudKitAvailability {
        let machOResult: MachOEntitlementResult
        if let executableURL = bundle.executableURL,
           let reader = FileHandleBinaryReader(url: executableURL) {
            machOResult = inspectMachO(reader: reader)
        } else {
            machOResult = .unreadable
        }

        if case .plist(let entitlements) = machOResult {
            return evaluate(entitlements: entitlements, preferredContainer: preferredContainer)
        }

        if let provisionURL = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: provisionURL),
           let entitlements = extractEntitlementsFromMobileProvision(data: data) {
            return evaluate(entitlements: entitlements, preferredContainer: preferredContainer)
        }

        switch machOResult {
        case .plist:
            return .unknown(fallbackContainerIdentifier: preferredContainer)
        case .derOnly, .unreadable:
            return .unknown(fallbackContainerIdentifier: preferredContainer)
        case .signedWithoutEntitlements, .unsigned:
            return .unavailable(reason: missingEntitlementMessage)
        }
    }

    static func evaluate(
        entitlements: [String: Any],
        preferredContainer: String = ICloudBackupStore.containerIdentifier
    ) -> CloudKitAvailability {
        let services = entitlements[icloudServicesKey] as? [String] ?? []
        let hasCloudKitService = services.contains {
            $0.caseInsensitiveCompare("CloudKit") == .orderedSame || $0 == "*"
        }
        guard hasCloudKitService else {
            return .unavailable(reason: missingEntitlementMessage)
        }

        let containers = (entitlements[icloudContainersKey] as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if containers.contains(preferredContainer) || containers.contains("*") {
            return .available(containerIdentifier: preferredContainer)
        }
        if let firstConcrete = containers.first(where: { !$0.contains("*") }) {
            return .available(containerIdentifier: firstConcrete)
        }
        return .unavailable(reason: missingEntitlementMessage)
    }

    static func extractEntitlementsFromMobileProvision(data: Data) -> [String: Any]? {
        let openTag = Data("<plist".utf8)
        let closeTag = Data("</plist>".utf8)
        guard let openRange = data.range(of: openTag),
              let closeRange = data.range(of: closeTag, options: [], in: openRange.lowerBound..<data.endIndex) else {
            return nil
        }
        let plistData = Data(data[openRange.lowerBound..<closeRange.upperBound])
        guard let root = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        return root["Entitlements"] as? [String: Any]
    }

    static func inspectMachO(data: Data) -> MachOEntitlementResult {
        inspectMachO(reader: DataBinaryReader(data: data))
    }

    private static func inspectMachO(reader: BinaryReader) -> MachOEntitlementResult {
        guard let sliceOffset = resolveMachOSliceOffset(reader: reader) else {
            return .unreadable
        }
        guard let header = reader.read(offset: sliceOffset, count: 32),
              readUInt32LE(header, at: 0) == mhMagic64 else {
            return .unreadable
        }

        let ncmds = Int(readUInt32LE(header, at: 16))
        let sizeofcmds = Int(readUInt32LE(header, at: 20))
        guard sizeofcmds >= 0, sizeofcmds <= maxLoadCommandsSize,
              let commandsData = reader.read(offset: sliceOffset + 32, count: sizeofcmds) else {
            return .unreadable
        }

        var cursor = 0
        var codeSignLocation: (offset: UInt64, size: Int)?
        var sectionEntitlementsLocation: (offset: UInt64, size: Int)?

        for _ in 0..<ncmds {
            guard cursor + 8 <= commandsData.count else { break }
            let cmd = readUInt32LE(commandsData, at: cursor)
            let cmdsize = Int(readUInt32LE(commandsData, at: cursor + 4))
            guard cmdsize >= 8, cursor + cmdsize <= commandsData.count else { break }

            if cmd == lcCodeSignature, cmdsize >= 16 {
                let dataoff = UInt64(readUInt32LE(commandsData, at: cursor + 8))
                let datasize = Int(readUInt32LE(commandsData, at: cursor + 12))
                let (resolvedOffset, overflow) = sliceOffset.addingReportingOverflow(dataoff)
                if datasize > 0, !overflow {
                    codeSignLocation = (resolvedOffset, datasize)
                }
            } else if cmd == lcSegment64, cmdsize >= 72, sectionEntitlementsLocation == nil {
                let segname = readCString(commandsData, at: cursor + 8, maxLength: 16)
                if segname == "__TEXT" {
                    let nsects = min(Int(readUInt32LE(commandsData, at: cursor + 64)), maxSectionCount)
                    var sectCursor = cursor + 72
                    for _ in 0..<nsects {
                        guard sectCursor + 80 <= cursor + cmdsize else { break }
                        let sectname = readCString(commandsData, at: sectCursor, maxLength: 16)
                        if sectname == "__entitlements" {
                            let size = readUInt64LE(commandsData, at: sectCursor + 40)
                            let offset = UInt64(readUInt32LE(commandsData, at: sectCursor + 48))
                            let (resolvedOffset, overflow) = sliceOffset.addingReportingOverflow(offset)
                            if size > 0, size <= UInt64(maxEntitlementsBlobSize), !overflow {
                                sectionEntitlementsLocation = (resolvedOffset, Int(size))
                            }
                            break
                        }
                        sectCursor += 80
                    }
                }
            }

            cursor += cmdsize
        }

        var sawSignedSuperBlob = false
        var sawDEREntitlements = false

        if let codeSign = codeSignLocation {
            switch inspectCodeSignature(reader: reader, offset: codeSign.offset, size: codeSign.size) {
            case .plist(let dict):
                return .plist(dict)
            case .derOnly:
                sawSignedSuperBlob = true
                sawDEREntitlements = true
            case .signedWithoutEntitlements:
                sawSignedSuperBlob = true
            case .unreadable:
                break
            }
        }

        if let section = sectionEntitlementsLocation,
           let plistData = reader.read(offset: section.offset, count: section.size),
           let dict = parsePlistDictionary(plistData) {
            return .plist(dict)
        }

        if sawDEREntitlements {
            return .derOnly
        }
        if sawSignedSuperBlob {
            return .signedWithoutEntitlements
        }
        return .unsigned
    }

    private enum CodeSignatureInspection {
        case plist([String: Any])
        case derOnly
        case signedWithoutEntitlements
        case unreadable
    }

    private static func inspectCodeSignature(
        reader: BinaryReader,
        offset: UInt64,
        size: Int
    ) -> CodeSignatureInspection {
        guard size >= 12, let superHeader = reader.read(offset: offset, count: 12) else {
            return .unreadable
        }
        guard readUInt32BE(superHeader, at: 0) == csMagicEmbeddedSignature else {
            return .unreadable
        }
        let count = Int(readUInt32BE(superHeader, at: 8))
        guard count >= 0, count <= maxCodeSignBlobCount else {
            return .unreadable
        }
        let indexBytes = count * 8
        guard 12 + indexBytes <= size,
              let indexData = reader.read(offset: offset + 12, count: indexBytes) else {
            return .unreadable
        }

        var sawDER = false
        for i in 0..<count {
            let blobOffset = UInt64(readUInt32BE(indexData, at: i * 8 + 4))
            let (blobStart, overflow) = offset.addingReportingOverflow(blobOffset)
            guard !overflow,
                  blobOffset + 8 <= UInt64(size),
                  let blobHeader = reader.read(offset: blobStart, count: 8) else {
                continue
            }
            let magic = readUInt32BE(blobHeader, at: 0)
            let length = Int(readUInt32BE(blobHeader, at: 4))
            if magic == csMagicEmbeddedEntitlements,
               length > 8,
               length <= maxEntitlementsBlobSize,
               blobOffset + UInt64(length) <= UInt64(size),
               let payload = reader.read(offset: blobStart + 8, count: length - 8),
               let dict = parsePlistDictionary(payload) {
                return .plist(dict)
            }
            if magic == csMagicEmbeddedDEREntitlements, length >= 8 {
                sawDER = true
            }
        }

        return sawDER ? .derOnly : .signedWithoutEntitlements
    }

    private static func resolveMachOSliceOffset(reader: BinaryReader) -> UInt64? {
        guard let head = reader.read(offset: 0, count: 8) else { return nil }
        let magicLE = readUInt32LE(head, at: 0)
        if magicLE == mhMagic64 {
            return 0
        }

        let magicBE = readUInt32BE(head, at: 0)
        let nfatArch = Int(readUInt32BE(head, at: 4))
        guard nfatArch > 0, nfatArch <= maxFatArchCount else { return nil }

        let preferredCPU: UInt32 = {
            #if arch(arm64)
            return 0x0100_000c
            #elseif arch(x86_64)
            return 0x0100_0007
            #else
            return 0x0100_000c
            #endif
        }()

        if magicBE == fatMagic {
            guard let table = reader.read(offset: 8, count: nfatArch * 20) else { return nil }
            var fallback: UInt64?
            for i in 0..<nfatArch {
                let base = i * 20
                let cpuType = readUInt32BE(table, at: base)
                let sliceOffset = UInt64(readUInt32BE(table, at: base + 8))
                if fallback == nil { fallback = sliceOffset }
                if cpuType == preferredCPU { return sliceOffset }
            }
            return fallback
        }

        if magicBE == fatMagic64 {
            guard let table = reader.read(offset: 8, count: nfatArch * 32) else { return nil }
            var fallback: UInt64?
            for i in 0..<nfatArch {
                let base = i * 32
                let cpuType = readUInt32BE(table, at: base)
                let sliceOffset = readUInt64BE(table, at: base + 8)
                if fallback == nil { fallback = sliceOffset }
                if cpuType == preferredCPU { return sliceOffset }
            }
            return fallback
        }

        return nil
    }

    private static func parsePlistDictionary(_ data: Data) -> [String: Any]? {
        try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24)
            | (UInt32(data[base + 1]) << 16)
            | (UInt32(data[base + 2]) << 8)
            | UInt32(data[base + 3])
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let lo = UInt64(readUInt32LE(data, at: offset))
        let hi = UInt64(readUInt32LE(data, at: offset + 4))
        return lo | (hi << 32)
    }

    private static func readUInt64BE(_ data: Data, at offset: Int) -> UInt64 {
        let hi = UInt64(readUInt32BE(data, at: offset))
        let lo = UInt64(readUInt32BE(data, at: offset + 4))
        return (hi << 32) | lo
    }

    private static func readCString(_ data: Data, at offset: Int, maxLength: Int) -> String {
        let base = data.startIndex + offset
        let slice = data[base..<(base + maxLength)]
        let bytes = slice.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
}

private protocol BinaryReader {
    func read(offset: UInt64, count: Int) -> Data?
}

private struct DataBinaryReader: BinaryReader {
    let data: Data

    func read(offset: UInt64, count: Int) -> Data? {
        guard count >= 0, offset <= UInt64(data.count), UInt64(count) <= UInt64(data.count) - offset else {
            return nil
        }
        let start = data.startIndex + Int(offset)
        return data[start..<(start + count)]
    }
}

private final class FileHandleBinaryReader: BinaryReader {
    private let handle: FileHandle
    private let fileSize: UInt64

    init?(url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let size = try? handle.seekToEnd() else {
            return nil
        }
        self.handle = handle
        self.fileSize = size
    }

    deinit {
        try? handle.close()
    }

    func read(offset: UInt64, count: Int) -> Data? {
        guard count >= 0, offset <= fileSize, UInt64(count) <= fileSize - offset else {
            return nil
        }
        if count == 0 { return Data() }
        do {
            try handle.seek(toOffset: offset)
            guard let chunk = try handle.read(upToCount: count), chunk.count == count else {
                return nil
            }
            return chunk
        } catch {
            return nil
        }
    }
}
