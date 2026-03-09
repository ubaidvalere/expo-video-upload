import Foundation

// MARK: - Upload State

enum UploadState: String, Codable {
    case idle = "idle"
    case picking = "picking"
    case ready = "ready"
    case initializing = "initializing"
    case uploading = "uploading"
    case paused = "paused"
    case completing = "completing"
    case done = "done"
    case failed = "failed"
}

// MARK: - Persisted Upload State

struct PersistedUploadState: Codable {
    var uploadId: String
    var fileKey: String
    var fileName: String
    var fileSize: Int64
    var totalChunks: Int
    var completedChunks: Int
    var collectedETags: [String: String]       // "partNumber" → ETag
    var stableFilePath: String                 // path in Documents/PendingUploads
    var bytesExpectedPerChunk: [String: Int64]
    var bytesSentPerChunk: [String: Int64]
    var progressValue: Double
}

// MARK: - Init Multipart

struct UploadInitRequest: Encodable {
    let fileName: String
    let fileType: String
    let chunkCount: Int
}

struct SignedUrlItem: Decodable {
    let partNumber: Int
    let uploadUrl: String
}

struct UploadInitResponse: Decodable {
    let uploadId: String
    let fileKey: String
    let signedUrls: [SignedUrlItem]
}

// MARK: - Resume Multipart

struct ResumeUploadRequest: Encodable {
    let uploadId: String
    let fileKey: String
    let chunkNumbers: [Int]
}

struct ResumeUploadResponse: Decodable {
    let signedUrls: [SignedUrlItem]
}

// MARK: - Complete Multipart

struct UploadPart: Encodable {
    let PartNumber: Int
    let ETag: String
}

struct UploadCompleteRequest: Encodable {
    let uploadId: String
    let fileKey: String
    let parts: [UploadPart]
}

struct UploadCompleteResponse: Decodable {
    let success: Bool
    let location: String
    let bucket: String
    let key: String
    let etag: String
}

// MARK: - Abort Multipart

struct AbortUploadRequest: Encodable {
    let uploadId: String
    let fileKey: String
}

// MARK: - Chunk Info

struct ChunkInfo {
    let index: Int          // 0-based
    let partNumber: Int     // 1-based (index + 1)
    let uploadURL: String
    let tempFileURL: URL
}
