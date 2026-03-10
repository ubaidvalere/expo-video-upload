import Foundation

enum UploadServiceError: LocalizedError {
    case invalidURL
    case noData
    case serverError(Int, String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:               return "Invalid URL."
        case .noData:                   return "No data returned from server."
        case .serverError(let code, let msg): return "Server error \(code): \(msg)"
        case .decodingError(let msg):   return "Decoding error: \(msg)"
        }
    }
}

actor UploadService {

    private var baseURL: String

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    init(baseURL: String = "") {
        self.baseURL = baseURL
    }

    func configure(baseURL: String) {
        self.baseURL = baseURL
    }

    // MARK: - Multipart Init

    func initMultipart(fileName: String, fileType: String, chunkCount: Int) async throws -> UploadInitResponse {
        let url = try makeURL("/api/multipart-init")
        let body = UploadInitRequest(fileName: fileName, fileType: fileType, chunkCount: chunkCount)
        return try await post(url: url, body: body)
    }

    // MARK: - Resume (fresh presigned URLs)

    func resumeMultipart(uploadId: String, fileKey: String, chunkNumbers: [Int]) async throws -> ResumeUploadResponse {
        let url = try makeURL("/api/multipart-resume")
        let body = ResumeUploadRequest(uploadId: uploadId, fileKey: fileKey, chunkNumbers: chunkNumbers)
        return try await post(url: url, body: body)
    }

    // MARK: - Complete

    func completeMultipart(uploadId: String, fileKey: String, parts: [UploadPart]) async throws -> UploadCompleteResponse {
        let url = try makeURL("/api/multipart-complete")
        let sortedParts = parts.sorted { $0.PartNumber < $1.PartNumber }
        let body = UploadCompleteRequest(uploadId: uploadId, fileKey: fileKey, parts: sortedParts)
        return try await post(url: url, body: body)
    }

    // MARK: - Abort

    func abortMultipart(uploadId: String, fileKey: String) async throws {
        let url = try makeURL("/api/multipart-abort")
        let body = AbortUploadRequest(uploadId: uploadId, fileKey: fileKey)
        let _: AnyCodableResponse = try await post(url: url, body: body)
    }

    // MARK: - Helpers

    private func makeURL(_ path: String) throws -> URL {
        guard !baseURL.isEmpty else {
            throw UploadServiceError.invalidURL
        }
        guard let url = URL(string: baseURL + path) else {
            throw UploadServiceError.invalidURL
        }
        return url
    }

    private func post<RequestBody: Encodable, Response: Decodable>(
        url: URL,
        body: RequestBody
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let message = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw UploadServiceError.serverError(http.statusCode, message)
        }

        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw UploadServiceError.decodingError(error.localizedDescription)
        }
    }
}

// Used for responses we don't need to decode (e.g. abort)
private struct AnyCodableResponse: Decodable {}
