import Foundation
import AVFoundation

@main struct PlaybackFailureChecks {
    static func main() {
        precondition(PlaybackFailurePolicy.unavailable(VKFailure.trackUnavailable))
        precondition(!PlaybackFailurePolicy.unavailable(VKFailure.login))
        precondition(!PlaybackFailurePolicy.unavailable(VKFailure.unavailable("rate limit")))
        precondition(PlaybackFailurePolicy.unavailable(NSError(domain: AVFoundationErrorDomain, code: AVError.fileFormatNotRecognized.rawValue)))
        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        let wrapped = NSError(domain: AVFoundationErrorDomain, code: AVError.failedToLoadMediaData.rawValue, userInfo: [NSUnderlyingErrorKey: timeout])
        precondition(!PlaybackFailurePolicy.unavailable(timeout))
        precondition(!PlaybackFailurePolicy.unavailable(wrapped))
        precondition(!PlaybackFailurePolicy.unavailable(URLError(.notConnectedToInternet)))
        precondition(PlaybackFailurePolicy.unavailable(NSError(domain: AVFoundationErrorDomain, code: AVError.failedToLoadMediaData.rawValue)))
        precondition(PlaybackFailurePolicy.unavailable(URLError(.badServerResponse), httpStatus: 404))
        precondition(!PlaybackFailurePolicy.unavailable(URLError(.badServerResponse), httpStatus: 503))
        print("Playback failure checks passed: unsupported format, denied/missing media, offline/timeout/cancellation, nested network errors and transient server failures")
    }
}
