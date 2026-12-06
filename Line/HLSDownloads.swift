import AVFoundation
import UIKit

@MainActor final class HLSDownloads: NSObject, ObservableObject, AVAssetDownloadDelegate {
    static let shared = HLSDownloads()
    static let identifier = "com.varsimple.Line.hls"
    @Published var active: Set<UUID> = []
    var onChange: (() -> Void)?
    var onFinished: ((UUID, String) -> Void)?
    var onFailure: ((UUID) -> Void)?
    var backgroundCompletion: (() -> Void)?
    private var locations: [Int: URL] = [:]
    private var session: AVAssetDownloadURLSession!
    override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        session = AVAssetDownloadURLSession(configuration: config, assetDownloadDelegate: self, delegateQueue: .main)
        Task {
            for task in await session.allTasks {
                if let value = task.taskDescription, let id = UUID(uuidString: value) { active.insert(id) }
            }
            onChange?()
        }
    }
    func start(trackID: UUID, url: URL) {
        guard !active.contains(trackID) else { return }
        let asset = AVURLAsset(url: url)
        guard let task = session.makeAssetDownloadTask(asset: asset, assetTitle: trackID.uuidString, assetArtworkData: nil, options: nil) else { onFailure?(trackID); return }
        task.taskDescription = trackID.uuidString; active.insert(trackID); onChange?(); task.resume()
    }
    func cancel(_ id: UUID) {
        Task { for task in await session.allTasks where task.taskDescription == id.uuidString { task.cancel() } }
    }
    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        Task { @MainActor in locations[assetDownloadTask.taskIdentifier] = location }
    }
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        Task { @MainActor in
            guard let value = task.taskDescription, let id = UUID(uuidString: value) else { return }
            active.remove(id); onChange?()
            let location = locations.removeValue(forKey: task.taskIdentifier)
            if error == nil, let location {
                let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path + "/"
                guard location.standardizedFileURL.path.hasPrefix(home) else { onFailure?(id); return }
                onFinished?(id, String(location.standardizedFileURL.path.dropFirst(home.count)))
            } else if (error as NSError?)?.code != NSURLErrorCancelled { onFailure?(id) }
        }
    }
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in backgroundCompletion?(); backgroundCompletion = nil }
    }
}
final class LineDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == HLSDownloads.identifier else { completionHandler(); return }
        HLSDownloads.shared.backgroundCompletion = completionHandler
    }
}
