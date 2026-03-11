import Foundation

// MARK: - Delegate Protocol

protocol ChunkUploadManagerDelegate: AnyObject {
    func chunkUploadManager(_ manager: ChunkUploadManager,
                            didUpdateBytesSent sent: Int64,
                            totalBytesSent: Int64,
                            totalBytesExpected: Int64,
                            forChunk partNumber: Int)

    func chunkUploadManager(_ manager: ChunkUploadManager,
                            didCompleteChunk partNumber: Int,
                            etag: String)

    func chunkUploadManager(_ manager: ChunkUploadManager,
                            didFailChunk partNumber: Int,
                            error: Error)
}

// MARK: - Manager

final class ChunkUploadManager: NSObject {

    weak var delegate: ChunkUploadManagerDelegate?

    private static let sessionBaseIdentifier = "expo.modules.videoupload.background.chunks"

    private var session: URLSession!

    private var activeTasks: [Int: URLSessionUploadTask] = [:]
    private var responseData: [Int: Data] = [:]
    private var httpResponses: [Int: HTTPURLResponse] = [:]

    override init() {
        super.init()
        recreateSession()
    }

    /// Invalidates current session and creates a fresh one with a unique identifier.
    /// This is required between uploads so the background session does not carry
    /// stale state that prevents delegate callbacks from firing.
    func recreateSession() {
        session?.invalidateAndCancel()
        activeTasks.removeAll()
        responseData.removeAll()
        httpResponses.removeAll()
        let uniqueId = "\(Self.sessionBaseIdentifier).\(UUID().uuidString)"
        let config = URLSessionConfiguration.background(withIdentifier: uniqueId)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    // MARK: - Start Uploading Chunks

    func startUploads(chunks: [ChunkInfo]) {
        for chunk in chunks {
            enqueueUpload(chunk: chunk)
        }
    }

    private func enqueueUpload(chunk: ChunkInfo) {
        guard let uploadURL = URL(string: chunk.uploadURL) else { return }

        var request = URLRequest(url: uploadURL)
        request.httpMethod = "PUT"

        let task = session.uploadTask(with: request, fromFile: chunk.tempFileURL)
        task.taskDescription = "\(chunk.partNumber)"
        activeTasks[chunk.partNumber] = task
        task.resume()
    }

    // MARK: - Pause

    func pauseAll() {
        activeTasks.values.forEach { $0.suspend() }
    }

    // MARK: - Resume

    func resumeAll() {
        activeTasks.values.forEach { $0.resume() }
    }

    // MARK: - Resume with fresh URLs

    func resumeWithFreshURLs(chunks: [ChunkInfo]) {
        for chunk in chunks {
            activeTasks.removeValue(forKey: chunk.partNumber)
            enqueueUpload(chunk: chunk)
        }
    }

    // MARK: - Cancel All

    func cancelAll() {
        // Invalidate the whole session so background tasks are torn down cleanly.
        // recreateSession() will build a fresh session for the next upload.
        recreateSession()
    }

    // MARK: - Helpers

    private func partNumber(from task: URLSessionTask) -> Int? {
        guard let desc = task.taskDescription, let num = Int(desc) else { return nil }
        return num
    }
}

// MARK: - URLSessionDataDelegate

extension ChunkUploadManager: URLSessionDataDelegate {

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse,
           let part = partNumber(from: dataTask) {
            httpResponses[part] = http
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive data: Data) {
        guard let part = partNumber(from: dataTask) else { return }
        if responseData[part] == nil {
            responseData[part] = data
        } else {
            responseData[part]?.append(data)
        }
    }
}

// MARK: - URLSessionTaskDelegate

extension ChunkUploadManager: URLSessionTaskDelegate {

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard let part = partNumber(from: task) else { return }
        delegate?.chunkUploadManager(self,
                                     didUpdateBytesSent: bytesSent,
                                     totalBytesSent: totalBytesSent,
                                     totalBytesExpected: totalBytesExpectedToSend,
                                     forChunk: part)
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        guard let part = partNumber(from: task) else { return }

        activeTasks.removeValue(forKey: part)
        defer {
            responseData.removeValue(forKey: part)
            httpResponses.removeValue(forKey: part)
        }

        if let error = error {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return }
            delegate?.chunkUploadManager(self, didFailChunk: part, error: error)
            return
        }

        let httpResponse = (task.response as? HTTPURLResponse) ?? httpResponses[part]
        let etag = httpResponse?.value(forHTTPHeaderField: "ETag")
                ?? httpResponse?.value(forHTTPHeaderField: "etag")
                ?? ""

        delegate?.chunkUploadManager(self, didCompleteChunk: part, etag: etag)
    }
}

// MARK: - URLSessionDelegate (background events)

extension ChunkUploadManager: URLSessionDelegate {
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        // In Expo, we might need a different way to handle background events
        // but for now we follow the Swift pattern.
        NotificationCenter.default.post(name: Notification.Name("BackgroundURLSessionDidFinishEvents"), object: nil)
    }
}
