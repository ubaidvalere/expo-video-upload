import Foundation
import ExpoModulesCore

final class VideoUploadManager: ChunkUploadManagerDelegate {
    
    private let service = UploadService()
    private let manager = ChunkUploadManager()
    
    private let chunkSize: Int = 5 * 1024 * 1024 // 5 MB
    
    private var fileURL: URL?
    private var stableFileURL: URL?
    private var uploadId: String?
    private var fileKey: String?
    
    private var totalChunks: Int = 0
    private var completedChunks: Int = 0
    private var progress: Double = 0
    
    private var signedUrls: [Int: String] = [:]
    private var chunkTempFiles: [Int: URL] = [:]
    private var collectedETags: [Int: String] = [:]
    private var bytesSentPerChunk: [Int: Int64] = [:]
    private var bytesExpectedPerChunk: [Int: Int64] = [:]
    
    var onProgress: ((Double) -> Void)?
    var onStateChange: ((String) -> Void)?
    var onCompleted: ((String) -> Void)?
    var onError: ((String) -> Void)?

    func configure(baseURL: String) {
        Task { await service.configure(baseURL: baseURL) }
    }

    // MARK: - Pending Upload

    /// Returns info about a persisted upload if one exists and the file is still present.
    func checkPendingUpload() -> [String: Any]? {
        guard let data = UserDefaults.standard.data(forKey: Self.persistenceKey),
              let state = try? JSONDecoder().decode(PersistedUploadState.self, from: data) else {
            return nil
        }
        guard FileManager.default.fileExists(atPath: state.stableFilePath) else {
            clearPersistedState()
            return nil
        }
        return [
            "uploadId": state.uploadId,
            "fileKey": state.fileKey,
            "fileName": state.fileName,
            "fileSize": state.fileSize,
            "totalChunks": state.totalChunks,
            "completedChunks": state.completedChunks,
            "progress": state.progressValue
        ]
    }

    /// Resumes a previously persisted upload after app restart.
    func resumePendingUpload() {
        guard uploadId != nil else {
            onError?("No pending upload found")
            return
        }
        resumeUpload()
    }
    
    private static let persistenceKey = "expo.modules.videoupload.persistedState"
    
    private static var pendingUploadsDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("PendingUploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    
    init() {
        manager.delegate = self
        // State is restored on demand via checkPendingUpload() / resumePendingUpload()
        // so that callbacks are guaranteed to be wired up before events fire.
        restoreStateVariables()
    }
    
    func startUpload(fileUri: String) {
        guard let url = URL(string: fileUri) else {
            onError?("Invalid file URI")
            return
        }
        
        // Reset state
        reset()
        
        onStateChange?("initializing")
        
        // Copy to stable location
        let stableURL = Self.pendingUploadsDir.appendingPathComponent(url.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: stableURL.path) {
                try FileManager.default.removeItem(at: stableURL)
            }
            try FileManager.default.copyItem(at: url, to: stableURL)
        } catch {
            onError?(error.localizedDescription)
            return
        }
        
        self.stableFileURL = stableURL
        self.fileURL = stableURL
        
        Task {
            await initializeUpload(url: stableURL)
        }
    }
    
    private func initializeUpload(url: URL) async {
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = (attrs[.size] as? Int64) ?? 0
            let fileName = url.lastPathComponent
            
            let count = Int(ceil(Double(fileSize) / Double(chunkSize)))
            self.totalChunks = count
            
            let mimeType = getMimeType(for: url)
            
            let response = try await service.initMultipart(
                fileName: fileName,
                fileType: mimeType,
                chunkCount: count
            )
            
            self.uploadId = response.uploadId
            self.fileKey = response.fileKey
            
            for item in response.signedUrls {
                signedUrls[item.partNumber] = item.uploadUrl
            }
            
            saveState()
            try await writeChunksAndStartUploading(fileURL: url, fileSize: Int(fileSize))
        } catch {
            onError?(error.localizedDescription)
        }
    }
    
    private func writeChunksAndStartUploading(fileURL: URL, fileSize: Int) async throws {
        let tmpDir = FileManager.default.temporaryDirectory
        var chunks: [ChunkInfo] = []
        
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        
        for index in 0..<totalChunks {
            let partNumber = index + 1
            let offset = index * chunkSize
            let length = min(chunkSize, fileSize - offset)
            
            try handle.seek(toOffset: UInt64(offset))
            let data = handle.readData(ofLength: length)
            
            let tempURL = tmpDir.appendingPathComponent("chunk_\(partNumber)_\(UUID().uuidString).tmp")
            try data.write(to: tempURL)
            
            chunkTempFiles[partNumber] = tempURL
            bytesExpectedPerChunk[partNumber] = Int64(length)
            bytesSentPerChunk[partNumber] = 0
            
            guard let uploadURL = signedUrls[partNumber] else {
                throw UploadServiceError.invalidURL
            }
            
            chunks.append(ChunkInfo(
                index: index,
                partNumber: partNumber,
                uploadURL: uploadURL,
                tempFileURL: tempURL
            ))
        }
        
        onStateChange?("uploading")
        manager.startUploads(chunks: chunks)
    }
    
    func pauseUpload() {
        manager.pauseAll()
        onStateChange?("paused")
        saveState()
    }
    
    func resumeUpload() {
        let incomplete = incompletePartNumbers()
        if incomplete.isEmpty {
            Task { await completeUpload() }
            return
        }

        // Check if temp files exist
        let allTempFilesExist = incomplete.allSatisfy { partNumber in
            guard let tempURL = chunkTempFiles[partNumber] else { return false }
            return FileManager.default.fileExists(atPath: tempURL.path)
        }

        if allTempFilesExist {
            manager.resumeAll()
            onStateChange?("uploading")
        } else {
            // Recalculate chunks from stable file if temp files lost
            onStateChange?("uploading")
            Task {
                await resumeWithFreshURLs(chunkNumbers: incomplete)
            }
        }
    }

    private func resumeWithFreshURLs(chunkNumbers: [Int]) async {
        guard let uid = uploadId, let fk = fileKey else { return }
        do {
            let response = try await service.resumeMultipart(uploadId: uid, fileKey: fk, chunkNumbers: chunkNumbers)
            var freshChunks: [ChunkInfo] = []
            
            let sourceURL = stableFileURL ?? fileURL
            guard let sourceURL = sourceURL else { return }
            
            let attrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
            let fileSize = (attrs[.size] as? Int) ?? 0

            for item in response.signedUrls {
                signedUrls[item.partNumber] = item.uploadUrl
                
                let index = item.partNumber - 1
                let offset = index * chunkSize
                let length = min(chunkSize, fileSize - offset)
                
                let handle = try FileHandle(forReadingFrom: sourceURL)
                try handle.seek(toOffset: UInt64(offset))
                let data = handle.readData(ofLength: length)
                try? handle.close()

                let tmpDir = FileManager.default.temporaryDirectory
                let tempURL = tmpDir.appendingPathComponent("chunk_\(item.partNumber)_\(UUID().uuidString).tmp")
                try data.write(to: tempURL)
                chunkTempFiles[item.partNumber] = tempURL

                freshChunks.append(ChunkInfo(
                    index: index,
                    partNumber: item.partNumber,
                    uploadURL: item.uploadUrl,
                    tempFileURL: tempURL
                ))
            }
            manager.resumeWithFreshURLs(chunks: freshChunks)
        } catch {
            onError?(error.localizedDescription)
        }
    }
    
    func abortUpload() {
        manager.cancelAll()
        cleanupAllTempFiles()
        
        guard let uid = uploadId, let fk = fileKey else {
            reset()
            return
        }
        
        Task {
            try? await service.abortMultipart(uploadId: uid, fileKey: fk)
            reset()
            onStateChange?("idle")
        }
    }
    
    // MARK: - ChunkUploadManagerDelegate
    
    func chunkUploadManager(_ manager: ChunkUploadManager, didUpdateBytesSent sent: Int64, totalBytesSent: Int64, totalBytesExpected: Int64, forChunk partNumber: Int) {
        bytesSentPerChunk[partNumber] = totalBytesSent
        if bytesExpectedPerChunk[partNumber] == nil || bytesExpectedPerChunk[partNumber] == 0 {
            bytesExpectedPerChunk[partNumber] = totalBytesExpected
        }
        recalculateProgress()
    }
    
    func chunkUploadManager(_ manager: ChunkUploadManager, didCompleteChunk partNumber: Int, etag: String) {
        collectedETags[partNumber] = etag
        bytesSentPerChunk[partNumber] = bytesExpectedPerChunk[partNumber] ?? bytesSentPerChunk[partNumber] ?? 0
        completedChunks = collectedETags.count
        recalculateProgress()
        saveState()
        
        if let tempURL = chunkTempFiles[partNumber] {
            try? FileManager.default.removeItem(at: tempURL)
            chunkTempFiles.removeValue(forKey: partNumber)
        }
        
        if collectedETags.count == totalChunks {
            Task { await completeUpload() }
        }
    }
    
    func chunkUploadManager(_ manager: ChunkUploadManager, didFailChunk partNumber: Int, error: Error) {
        onError?(error.localizedDescription)
    }
    
    private func completeUpload() async {
        guard let uid = uploadId, let fk = fileKey else { return }
        onStateChange?("completing")
        
        let parts = collectedETags.map { UploadPart(PartNumber: $0.key, ETag: $0.value) }
        
        do {
            let response = try await service.completeMultipart(uploadId: uid, fileKey: fk, parts: parts)
            cleanupAllTempFiles()
            cleanupStableFile()
            clearPersistedState()
            onStateChange?("done")
            onCompleted?(response.location)
        } catch {
            onError?(error.localizedDescription)
        }
    }
    
    private func recalculateProgress() {
        let totalSent = bytesSentPerChunk.values.reduce(0, +)
        let totalExpected = bytesExpectedPerChunk.values.reduce(0, +)
        guard totalExpected > 0 else { return }
        let newProgress = Double(totalSent) / Double(totalExpected)
        if newProgress != self.progress {
            self.progress = newProgress
            onProgress?(newProgress)
        }
    }

    private func incompletePartNumbers() -> [Int] {
        (1...max(1, totalChunks)).filter { collectedETags[$0] == nil }
    }
    
    private func cleanupAllTempFiles() {
        for (_, url) in chunkTempFiles {
            try? FileManager.default.removeItem(at: url)
        }
        chunkTempFiles.removeAll()
    }
    
    private func cleanupStableFile() {
        if let url = stableFileURL {
            try? FileManager.default.removeItem(at: url)
            stableFileURL = nil
        }
    }
    
    private func reset() {
        cleanupAllTempFiles()
        cleanupStableFile()
        clearPersistedState()
        progress = 0
        completedChunks = 0
        totalChunks = 0
        fileURL = nil
        uploadId = nil
        fileKey = nil
        signedUrls.removeAll()
        chunkTempFiles.removeAll()
        collectedETags.removeAll()
        bytesSentPerChunk.removeAll()
        bytesExpectedPerChunk.removeAll()
        // Recreate session so the next upload gets clean delegate callbacks
        manager.cancelAll()
    }
    
    private func getMimeType(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "mp4":  return "video/mp4"
        case "mov":  return "video/quicktime"
        default:     return "video/mp4"
        }
    }

    // MARK: - Persistence
    
    private func saveState() {
        guard let uid = uploadId, let fk = fileKey,
              let filePath = stableFileURL?.path else { return }

        let state = PersistedUploadState(
            uploadId: uid,
            fileKey: fk,
            fileName: stableFileURL?.lastPathComponent ?? "",
            fileSize: (try? FileManager.default.attributesOfItem(atPath: filePath)[.size] as? Int64) ?? 0,
            totalChunks: totalChunks,
            completedChunks: completedChunks,
            collectedETags: Dictionary(uniqueKeysWithValues: collectedETags.map { ("\($0.key)", $0.value) }),
            stableFilePath: filePath,
            bytesExpectedPerChunk: Dictionary(uniqueKeysWithValues: bytesExpectedPerChunk.map { ("\($0.key)", $0.value) }),
            bytesSentPerChunk: Dictionary(uniqueKeysWithValues: bytesSentPerChunk.map { ("\($0.key)", $0.value) }),
            progressValue: progress
        )

        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.persistenceKey)
        }
    }

    /// Restores state variables from persistence without firing any events.
    /// Called from init() so state is available before callbacks are wired.
    private func restoreStateVariables() {
        guard let data = UserDefaults.standard.data(forKey: Self.persistenceKey),
              let state = try? JSONDecoder().decode(PersistedUploadState.self, from: data) else { return }

        let stableURL = URL(fileURLWithPath: state.stableFilePath)
        guard FileManager.default.fileExists(atPath: stableURL.path) else {
            clearPersistedState()
            return
        }

        uploadId = state.uploadId
        fileKey = state.fileKey
        totalChunks = state.totalChunks
        completedChunks = state.completedChunks
        stableFileURL = stableURL
        fileURL = stableURL
        progress = state.progressValue

        collectedETags = Dictionary(uniqueKeysWithValues: state.collectedETags.compactMap { key, value in
            guard let intKey = Int(key) else { return nil }
            return (intKey, value)
        })
        bytesExpectedPerChunk = Dictionary(uniqueKeysWithValues: state.bytesExpectedPerChunk.compactMap { key, value in
            guard let intKey = Int(key) else { return nil }
            return (intKey, value)
        })
        bytesSentPerChunk = Dictionary(uniqueKeysWithValues: state.bytesSentPerChunk.compactMap { key, value in
            guard let intKey = Int(key) else { return nil }
            return (intKey, value)
        })
    }

    private func clearPersistedState() {
        UserDefaults.standard.removeObject(forKey: Self.persistenceKey)
    }
}
