//
//  CoverStore.swift
//  mtsk
//
//  Created by Codex on 2026/3/26.
//

import CryptoKit
import Foundation

actor CoverStore {
    typealias DataTransformer = (Data) async -> Data?

    private let fileManager: FileManager
    private let directoryURL: URL
    private let session: URLSession
    private enum DownloadOutcome: Sendable {
        case stored(String)
        /// HTTP 4xx/5xx or a non-image body: retrying soon will not help.
        case permanentFailure
        /// Timeout, offline or connection reset: worth retrying shortly.
        case transientFailure
    }

    /// 一次共享下载及其等待者集合。等待者取消只移除自己；只有没有任何有效等待者时才取消共享任务。
    private final class InFlightDownload: @unchecked Sendable {
        let task: Task<DownloadOutcome, Never>
        private let lock = NSLock()
        private var waiters: Set<UUID>
        private var abandoned = false

        init(task: Task<DownloadOutcome, Never>, waiterID: UUID) {
            self.task = task
            self.waiters = [waiterID]
        }

        func addWaiter(_ id: UUID) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !abandoned else { return false }
            waiters.insert(id)
            return true
        }

        /// 返回 true 表示已无有效等待者，调用方应取消共享任务。
        func removeWaiter(_ id: UUID, cancelIfEmpty: Bool) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard waiters.remove(id) != nil else { return false }
            guard cancelIfEmpty, waiters.isEmpty else { return false }
            abandoned = true
            return true
        }

        var waiterCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return waiters.count
        }
    }

    private var inFlightDownloads: [String: InFlightDownload] = [:]
    private var failedDownloadTimes: [String: (at: Date, ttl: TimeInterval)] = [:]
    private let permanentFailureTTL: TimeInterval = 600
    private let transientFailureTTL: TimeInterval = 20
    private let requestTimeout: TimeInterval = 20

    init(fileManager: FileManager = .default, directoryURL: URL? = nil, session: URLSession = .shared) {
        self.fileManager = fileManager
        self.session = session
        let coverDirectory: URL
        if let directoryURL {
            coverDirectory = directoryURL
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let root = base.appendingPathComponent("mtsk", isDirectory: true)
            coverDirectory = root.appendingPathComponent("cover-cache", isDirectory: true)
        }
        try? fileManager.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
        self.directoryURL = coverDirectory
    }

    func cachedPath(forRemoteURL remoteURLString: String?, cacheKeySalt: String? = nil) -> String? {
        guard let remoteURLString = normalizedRemoteURLString(remoteURLString) else { return nil }
        let localURL = localFileURL(forRemoteURLString: remoteURLString, cacheKeySalt: cacheKeySalt)
        guard fileManager.fileExists(atPath: localURL.path) else {
            return nil
        }
        return localURL.path
    }

    func cacheCoverIfNeeded(
        remoteURLString: String?,
        cacheKeySalt: String? = nil,
        requestHeaders: [String: String] = [:],
        dataTransformer: DataTransformer? = nil
    ) async -> String? {
        guard !Task.isCancelled else { return nil }
        guard let remoteURLString = normalizedRemoteURLString(remoteURLString) else { return nil }
        if let existing = cachedPath(forRemoteURL: remoteURLString, cacheKeySalt: cacheKeySalt) {
            return existing
        }
        guard let remoteURL = URL(string: remoteURLString) else { return nil }
        let requestKey = coverRequestKey(remoteURLString: remoteURLString, cacheKeySalt: cacheKeySalt)
        guard !isRecentlyFailed(requestKey) else {
            return nil
        }
        let waiterID = UUID()
        let inFlight: InFlightDownload
        if let existing = inFlightDownloads[requestKey], existing.addWaiter(waiterID) {
            inFlight = existing
        } else {
            let task = Task { [remoteURL, remoteURLString, cacheKeySalt, requestHeaders, dataTransformer] in
                await self.downloadAndCacheCover(
                    remoteURL: remoteURL,
                    remoteURLString: remoteURLString,
                    cacheKeySalt: cacheKeySalt,
                    requestHeaders: requestHeaders,
                    dataTransformer: dataTransformer
                )
            }
            inFlight = InFlightDownload(task: task, waiterID: waiterID)
            inFlightDownloads[requestKey] = inFlight
        }
        let outcome = await withTaskCancellationHandler {
            await inFlight.task.value
        } onCancel: {
            // 每个等待者的取消只移除自己；仍有其他等待者时共享下载继续完成。
            if inFlight.removeWaiter(waiterID, cancelIfEmpty: true) {
                inFlight.task.cancel()
            }
        }
        inFlight.removeWaiter(waiterID, cancelIfEmpty: false)
        if inFlightDownloads[requestKey] === inFlight, inFlight.waiterCount == 0 {
            inFlightDownloads[requestKey] = nil
        }
        // 调用方取消不算下载失败：不写失败 TTL，直接返回 nil。
        if Task.isCancelled { return nil }
        switch outcome {
        case .stored(let path):
            failedDownloadTimes[requestKey] = nil
            return path
        case .permanentFailure:
            failedDownloadTimes[requestKey] = (Date(), permanentFailureTTL)
            return nil
        case .transientFailure:
            failedDownloadTimes[requestKey] = (Date(), transientFailureTTL)
            return nil
        }
    }

    private func downloadAndCacheCover(
        remoteURL: URL,
        remoteURLString: String,
        cacheKeySalt: String?,
        requestHeaders: [String: String],
        dataTransformer: DataTransformer?
    ) async -> DownloadOutcome {
        let primary = await downloadCoverAttempt(
            url: remoteURL,
            originalRemoteURLString: remoteURLString,
            cacheKeySalt: cacheKeySalt,
            requestHeaders: requestHeaders,
            dataTransformer: dataTransformer
        )
        if case .stored = primary { return primary }
        // 封面经 images.weserv.nl 等代理失败时，回退直连原图重试一次。
        if let directString = CoverRequestReference.directImageURL(from: remoteURLString),
           let directURL = URL(string: directString), directURL != remoteURL {
            return await downloadCoverAttempt(
                url: directURL,
                originalRemoteURLString: remoteURLString,
                cacheKeySalt: cacheKeySalt,
                requestHeaders: requestHeaders,
                dataTransformer: dataTransformer
            )
        }
        return primary
    }

    private func downloadCoverAttempt(
        url: URL,
        originalRemoteURLString: String,
        cacheKeySalt: String?,
        requestHeaders: [String: String],
        dataTransformer: DataTransformer?
    ) async -> DownloadOutcome {
        if Task.isCancelled { return .transientFailure }
        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        // 代理是第三方：不要把书源的 Authorization / Cookie / Referer 发给它。
        let headers = CoverRequestReference.headersForRequest(requestHeaders, url: url)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await session.data(for: request)
            if Task.isCancelled { return .transientFailure }
            if let http = response as? HTTPURLResponse,
               !(200 ... 299).contains(http.statusCode) {
                // 5xx 多为站点瞬时抖动，短时间后值得再试；4xx 通常是防盗链/不存在。
                return http.statusCode >= 500 ? .transientFailure : .permanentFailure
            }
            guard !data.isEmpty else { return .permanentFailure }

            let imageData: Data
            if let dataTransformer {
                guard let transformed = await dataTransformer(data), !transformed.isEmpty else {
                    return .permanentFailure
                }
                imageData = transformed
            } else {
                // 部分图片 CDN（例如拷贝漫画的 s*.mangafunb.fun 节点）把 JPEG/PNG 以
                // `binary/octet-stream` 下发，Content-Type 不可信：不是 image/* 时用文件头
                // 确认确实是图片，避免把 HTML 错误页写进封面缓存，同时不再误杀这类封面。
                if let mimeType = response.mimeType?.lowercased(),
                   !mimeType.hasPrefix("image/"),
                   !Self.looksLikeImageData(data) {
                    return .permanentFailure
                }
                imageData = data
            }

            let localURL = localFileURL(
                forRemoteURLString: originalRemoteURLString,
                cacheKeySalt: cacheKeySalt
            )
            try imageData.write(to: localURL, options: [.atomic])
            return .stored(localURL.path)
        } catch {
            return .transientFailure
        }
    }

    /// 按文件头判断字节是否像图片（JPEG / PNG / GIF / WebP / BMP / TIFF / HEIC·AVIF 等 `ftyp` 容器）。
    /// 只用于 Content-Type 不是 `image/*` 时兜底放行，最终仍由图片解码器校验。
    static func looksLikeImageData(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(16))
        guard bytes.count >= 4 else { return false }
        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return true } // JPEG
        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 { return true } // PNG
        if bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 { return true } // GIF
        if bytes[0] == 0x42, bytes[1] == 0x4D { return true } // BMP
        if bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes.count >= 12,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 { return true } // WebP
        if bytes[0] == 0x49, bytes[1] == 0x49, bytes[2] == 0x2A, bytes[3] == 0x00 { return true } // TIFF LE
        if bytes[0] == 0x4D, bytes[1] == 0x4D, bytes[2] == 0x00, bytes[3] == 0x2A { return true } // TIFF BE
        if bytes.count >= 12,
           bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 { return true } // HEIC / AVIF
        return false
    }

    private func coverRequestKey(remoteURLString: String, cacheKeySalt: String?) -> String {
        [remoteURLString, cacheKeySalt ?? ""].joined(separator: "|")
    }

    private func isRecentlyFailed(_ requestKey: String, now: Date = Date()) -> Bool {
        guard let failure = failedDownloadTimes[requestKey] else {
            return false
        }
        guard now.timeIntervalSince(failure.at) < failure.ttl else {
            failedDownloadTimes[requestKey] = nil
            return false
        }
        return true
    }

    func cacheFileCount() -> Int {
        (try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).count) ?? 0
    }

    func cacheSizeInBytes() -> Int64 {
        let urls = (try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return urls.reduce(into: Int64(0)) { partial, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            partial += Int64(values?.fileSize ?? 0)
        }
    }

    func clearCache() throws {
        let urls = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for url in urls {
            try? fileManager.removeItem(at: url)
        }
    }

    private func normalizedRemoteURLString(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return raw
    }

    private func localFileURL(forRemoteURLString remoteURLString: String, cacheKeySalt: String?) -> URL {
        let cacheKey = [remoteURLString, cacheKeySalt ?? ""].joined(separator: "|")
        let digest = SHA256.hash(data: Data(cacheKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let safeExtension = safeExtension(remoteURLString: remoteURLString)
        return directoryURL.appendingPathComponent("\(hex).\(safeExtension)")
    }

    private func safeExtension(remoteURLString: String) -> String {
        if let ext = URL(string: remoteURLString)?.pathExtension.lowercased(),
           ["jpg", "jpeg", "png", "webp", "gif", "bmp"].contains(ext) {
            return ext
        }
        return "img"
    }
}
