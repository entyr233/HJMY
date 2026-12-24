import Foundation
import CryptoKit

struct ICloudBackupRecord: Identifiable, Equatable, Sendable {
    let url: URL
    let modifiedAt: Date
    let isUploaded: Bool
    let uploadError: String?
    var id: String { url.lastPathComponent }
}

@MainActor
final class ICloudBackupStore: ObservableObject {
    nonisolated static let containerIdentifier = "iCloud.com.mantou.mtsk"
    @Published private(set) var records: [ICloudBackupRecord] = []
    @Published private(set) var isSearching = false
    @Published private(set) var accountID: String?
    private(set) var directory: URL?
    private var query: NSMetadataQuery?
    private var queryObservers: [NSObjectProtocol] = []
    private var accountObserver: NSObjectProtocol?
    private var generation = 0
    private var directoryUploads: [String: Bool] = [:]
    private var uploadRefreshTask: Task<Void, Never>?
    private let accountProvider: @Sendable () -> String?
    private let containerProvider: @Sendable () async -> URL?

    init(accountProvider: @escaping @Sendable () -> String? = ICloudBackupStore.currentAccountID,
         containerProvider: @escaping @Sendable () async -> URL? = {
             await Task.detached(priority: .utility) {
                 FileManager.default.url(forUbiquityContainerIdentifier: ICloudBackupStore.containerIdentifier)
             }.value
         }) {
        self.accountProvider = accountProvider
        self.containerProvider = containerProvider
        accountObserver = NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.disconnect()
                // Only the entitlement-checked controller may reconnect.
            }
        }
    }

    deinit {
        uploadRefreshTask?.cancel()
        if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) }
        queryObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    nonisolated static func currentAccountID() -> String? {
        guard let token = FileManager.default.ubiquityIdentityToken,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func disconnect() {
        generation += 1
        uploadRefreshTask?.cancel()
        uploadRefreshTask = nil
        directoryUploads = [:]
        query?.stop()
        query = nil
        queryObservers.forEach { NotificationCenter.default.removeObserver($0) }
        queryObservers = []
        records = []
        directory = nil
        accountID = nil
        isSearching = false
    }

    func connect() async throws {
        guard let account = accountProvider() else {
            disconnect()
            throw ICloudBackupError.unavailable
        }
        if accountID == account, directory != nil, query != nil { collectResults(); return }
        disconnect()
        let expectedGeneration = generation
        let root = await containerProvider()
        guard accountProvider() == account, generation == expectedGeneration else { throw ICloudBackupError.accountChanged }
        guard let root else { throw ICloudBackupError.unavailable }
        let folder = root.appendingPathComponent("Documents/Backups", isDirectory: true)
        try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }.value
        guard accountProvider() == account, generation == expectedGeneration else { throw ICloudBackupError.accountChanged }
        directory = folder
        accountID = account
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE %@", NSMetadataItemFSNameKey, "*." + ICloudBackupPackage.fileExtension)
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, Notification.Name.NSMetadataQueryDidUpdate] {
            queryObservers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.collectResults() }
            })
        }
        self.query = query
        isSearching = true
        guard query.start() else {
            disconnect()
            throw ICloudBackupError.unavailable
        }
    }

    private func collectResults() {
        guard let query, let directory, accountID == accountProvider() else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }
        let previous = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.isUploaded) })
        directoryUploads = [:]
        records = query.results.compactMap { item -> ICloudBackupRecord? in
            guard let item = item as? NSMetadataItem,
                  let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL,
                  url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL,
                  url.pathExtension == ICloudBackupPackage.fileExtension else { return nil }
            let directoryUploaded = item.value(forAttribute: NSMetadataUbiquitousItemIsUploadedKey) as? Bool ?? false
            let uploadError = (item.value(forAttribute: NSMetadataUbiquitousItemUploadingErrorKey) as? Error)?.localizedDescription
            directoryUploads[url.lastPathComponent] = directoryUploaded
            return ICloudBackupRecord(
                url: url,
                modifiedAt: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date ?? .distantPast,
                isUploaded: uploadError == nil && previous[url.lastPathComponent] == true,
                uploadError: uploadError
            )
        }.sorted { $0.modifiedAt > $1.modifiedAt }
        isSearching = false
        refreshUploadStates()
    }

    nonisolated static func isUploadComplete(
        directoryUploaded: Bool,
        directoryIsRemotePlaceholder: Bool = false,
        packageName: String,
        uploadedFiles: Set<String>,
        inspectedLocalFileCount: Int? = nil,
        uploadError: String? = nil
    ) -> Bool {
        guard uploadError == nil else { return false }
        let required = ICloudBackupPackage.uploadPayloadNames(packageName: packageName)
        if required.allSatisfy(uploadedFiles.contains) {
            return true
        }
        // 跨设备尚未拉取目录内容时，本机还没有载荷文件或占位项；此时目录本身已被 iCloud 确认即视为云端已上传。
        if inspectedLocalFileCount == 0, directoryUploaded || directoryIsRemotePlaceholder {
            return true
        }
        return false
    }

    private nonisolated static func inspectPayloadFile(
        named name: String,
        in packageURL: URL
    ) -> (foundOnDisk: Bool, isUploaded: Bool, uploadError: String?) {
        let directURL = URL(fileURLWithPath: packageURL.appendingPathComponent(name).path)
        let placeholderURL = URL(fileURLWithPath: packageURL.appendingPathComponent(".\(name).icloud").path)
        let targetURL: URL
        if FileManager.default.fileExists(atPath: directURL.path) {
            targetURL = directURL
        } else if FileManager.default.fileExists(atPath: placeholderURL.path) {
            targetURL = placeholderURL
        } else {
            return (false, false, nil)
        }
        let keys: Set<URLResourceKey> = [
            .ubiquitousItemIsUploadedKey,
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemUploadingErrorKey
        ]
        let values = try? targetURL.resourceValues(forKeys: keys)
        let uploadError = values?.ubiquitousItemUploadingError?.localizedDescription
        let isUploaded = uploadError == nil && (
            values?.ubiquitousItemIsUploaded == true
                || values?.ubiquitousItemDownloadingStatus == .notDownloaded
        )
        return (true, isUploaded, uploadError)
    }

    /// Plain iCloud directories may leave `NSMetadataUbiquitousItemIsUploadedKey` unset even after
    /// all payloads upload. Inspect each fixed payload (and live directory values) off the main actor.
    private func refreshUploadStates() {
        uploadRefreshTask?.cancel()
        let candidates = records
        let directoryStates = directoryUploads
        let expectedGeneration = generation
        guard !candidates.isEmpty, let expectedAccount = accountID else { uploadRefreshTask = nil; return }
        uploadRefreshTask = Task { [weak self] in
            let work = Task.detached(priority: .utility) { () -> [ICloudBackupRecord]? in
                let dirKeys: Set<URLResourceKey> = [
                    .ubiquitousItemIsUploadedKey,
                    .ubiquitousItemDownloadingStatusKey,
                    .ubiquitousItemUploadingErrorKey
                ]
                var updated: [ICloudBackupRecord] = []
                for record in candidates {
                    guard !Task.isCancelled else { return nil }
                    let dirURL = URL(fileURLWithPath: record.url.path)
                    let dirValues = try? dirURL.resourceValues(forKeys: dirKeys)
                    let directoryUploaded = directoryStates[record.id] == true
                        || dirValues?.ubiquitousItemIsUploaded == true
                    let directoryIsRemotePlaceholder = dirValues?.ubiquitousItemDownloadingStatus == .notDownloaded
                    var uploadError = record.uploadError ?? dirValues?.ubiquitousItemUploadingError?.localizedDescription
                    var uploaded: Set<String> = []
                    var inspectedCount = 0
                    for name in ICloudBackupPackage.uploadPayloadNames(packageName: record.id) {
                        guard !Task.isCancelled else { return nil }
                        let state = Self.inspectPayloadFile(named: name, in: record.url)
                        if state.foundOnDisk { inspectedCount += 1 }
                        if state.isUploaded { uploaded.insert(name) }
                        if uploadError == nil, let payloadError = state.uploadError {
                            uploadError = payloadError
                        }
                    }
                    updated.append(ICloudBackupRecord(
                        url: record.url,
                        modifiedAt: record.modifiedAt,
                        isUploaded: Self.isUploadComplete(
                            directoryUploaded: directoryUploaded,
                            directoryIsRemotePlaceholder: directoryIsRemotePlaceholder,
                            packageName: record.id,
                            uploadedFiles: uploaded,
                            inspectedLocalFileCount: inspectedCount,
                            uploadError: uploadError
                        ),
                        uploadError: uploadError
                    ))
                }
                return updated
            }
            let updated = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, let self, let updated, self.generation == expectedGeneration,
                  self.accountID == expectedAccount, self.accountProvider() == expectedAccount else { return }
            self.records = updated
            if updated.contains(where: { !$0.isUploaded && $0.uploadError == nil }) {
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
                guard !Task.isCancelled, self.generation == expectedGeneration else { return }
                self.uploadRefreshTask = nil
                self.refreshUploadStates()
            } else { self.uploadRefreshTask = nil }
        }
    }

    /// setUbiquitous moves the already complete package into the app container.
    /// Completion means queued for iCloud, not confirmed uploaded; metadata drives that UI state.
    func publish(_ package: URL) async throws {
        try await connect()
        guard let directory, let account = accountID else { throw ICloudBackupError.unavailable }
        let accountProvider = accountProvider
        let destination = directory.appendingPathComponent(package.lastPathComponent, isDirectory: true)
        let work = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            guard accountProvider() == account else { throw ICloudBackupError.accountChanged }
            try FileManager.default.setUbiquitous(true, itemAt: package, destinationURL: destination)
        }
        try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        guard accountProvider() == account else { throw ICloudBackupError.accountChanged }
        collectResults()
    }

    func localCopy(of record: ICloudBackupRecord, to parent: URL) async throws -> URL {
        try await connect()
        try requireOwned(record)
        guard let account = accountID else { throw ICloudBackupError.unavailable }
        let accountProvider = accountProvider
        let destination = parent.appendingPathComponent(record.id, isDirectory: true)
        let coordinator = CoordinatedBackupAccess()
        let downloadDeadline = Task {
            do { try await Task.sleep(nanoseconds: 120_000_000_000) } catch { return }
            coordinator.expireIfWaiting()
        }
        defer { downloadDeadline.cancel() }
        let work = Task.detached(priority: .userInitiated) {
            guard accountProvider() == account else { throw ICloudBackupError.accountChanged }
            try FileManager.default.startDownloadingUbiquitousItem(at: record.url)
            try coordinator.copy(from: record.url, to: destination)
            try Task.checkCancellation()
            guard accountProvider() == account else { throw ICloudBackupError.accountChanged }
            _ = try ICloudBackupPackage.validate(destination)
            return destination
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
            coordinator.cancel()
        }
    }

    func delete(_ record: ICloudBackupRecord) async throws {
        try await connect()
        try requireOwned(record)
        guard let account = accountID else { throw ICloudBackupError.unavailable }
        let accountProvider = accountProvider
        try await Task.detached(priority: .utility) {
            guard accountProvider() == account else { throw ICloudBackupError.accountChanged }
            var coordinationError: NSError?
            var deletionError: Error?
            NSFileCoordinator().coordinate(writingItemAt: record.url, options: .forDeleting, error: &coordinationError) { url in
                do { try FileManager.default.removeItem(at: url) } catch { deletionError = error }
            }
            if let coordinationError { throw coordinationError }
            if let deletionError { throw deletionError }
        }.value
        records.removeAll { $0.id == record.id }
        directoryUploads.removeValue(forKey: record.id)
        refreshUploadStates()
    }

    private func requireOwned(_ record: ICloudBackupRecord) throws {
        guard let directory, accountID == accountProvider(),
              record.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL,
              records.contains(where: { $0.id == record.id }) else { throw ICloudBackupError.accountChanged }
    }
}

/// The Foundation coordinator is safe to cancel from the cancellation handler.
private final class CoordinatedBackupAccess: @unchecked Sendable {
    private let coordinator = NSFileCoordinator()
    private let lock = NSLock()
    private var reading = false
    private var expired = false
    func cancel() { coordinator.cancel() }
    func expireIfWaiting() {
        lock.lock()
        let shouldCancel = !reading
        if shouldCancel { expired = true }
        lock.unlock()
        if shouldCancel { coordinator.cancel() }
    }
    private func beginReading() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !expired else { throw ICloudBackupError.downloadPending }
        reading = true
    }
    func copy(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var copyError: Error?
        coordinator.coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { url in
            do {
                try Task.checkCancellation()
                try beginReading()
                let manifest = try ICloudBackupPackage.readManifest(url)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                // Never recursively copy untrusted package contents. Unknown files and symlinks are excluded.
                for (name, entry) in manifest.files {
                    let source = url.appendingPathComponent(name)
                    guard try ICloudBackupPackage.regularFileSize(source) == entry.bytes else { throw ICloudBackupError.invalid }
                    let target = destination.appendingPathComponent(name)
                    FileManager.default.createFile(atPath: target.path, contents: nil)
                    let input = try FileHandle(forReadingFrom: source)
                    defer { try? input.close() }
                    let output = try FileHandle(forWritingTo: target)
                    defer { try? output.close() }
                    var copied: Int64 = 0
                    while true {
                        try Task.checkCancellation()
                        let chunkSize: Int = try autoreleasepool {
                            guard let data = try input.read(upToCount: 256 * 1024), !data.isEmpty else { return 0 }
                            let next = copied + Int64(data.count)
                            guard next <= entry.bytes else { throw ICloudBackupError.invalid }
                            try output.write(contentsOf: data)
                            return data.count
                        }
                        guard chunkSize > 0 else { break }
                        copied += Int64(chunkSize)
                    }
                    guard copied == entry.bytes else { throw ICloudBackupError.invalid }
                }
                let manifestData = try ICloudBackupPackage.readBounded(url.appendingPathComponent(ICloudBackupPackage.manifestName), maximumBytes: 64 * 1024)
                try manifestData.write(to: destination.appendingPathComponent(ICloudBackupPackage.manifestName), options: .atomic)
            } catch { copyError = error }
        }
        lock.lock()
        let didExpire = expired
        lock.unlock()
        if didExpire { throw ICloudBackupError.downloadPending }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        guard FileManager.default.fileExists(atPath: destination.path) else { throw ICloudBackupError.downloadPending }
    }
}
