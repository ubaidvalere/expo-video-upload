import ExpoModulesCore

public class ExpoVideoUploadModule: Module {
  private let manager = VideoUploadManager()

  public func definition() -> ModuleDefinition {
    Name("ExpoVideoUpload")

    Events("onProgress", "onStateChange", "onCompleted", "onError")

    OnCreate {
      manager.onProgress = { [weak self] progress in
        self?.sendEvent("onProgress", [
          "progress": progress
        ])
      }

      manager.onStateChange = { [weak self] state in
        self?.sendEvent("onStateChange", [
          "state": state
        ])
      }

      manager.onCompleted = { [weak self] location in
        self?.sendEvent("onCompleted", [
          "location": location
        ])
      }

      manager.onError = { [weak self] message in
        self?.sendEvent("onError", [
          "message": message
        ])
      }
    }

    AsyncFunction("startUpload") { (fileUri: String) in
      manager.startUpload(fileUri: fileUri)
    }

    AsyncFunction("configure") { (options: [String: String]) in
      if let baseURL = options["baseURL"] {
        manager.configure(baseURL: baseURL)
      }
    }

    Function("pauseUpload") {
      manager.pauseUpload()
    }

    Function("resumeUpload") {
      manager.resumeUpload()
    }

    Function("abortUpload") {
      manager.abortUpload()
    }

    Function("checkPendingUpload") -> [String: Any]? {
      manager.checkPendingUpload()
    }

    Function("resumePendingUpload") {
      manager.resumePendingUpload()
    }
  }
}
