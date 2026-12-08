import Foundation
import AVFoundation

// A connection failure must never permanently disable an otherwise valid track.
enum PlaybackFailurePolicy {
    static func unavailable(_ error: Error, httpStatus: Int? = nil) -> Bool {
        if case VKFailure.trackUnavailable = error { return true }
        if let status = httpStatus, [403, 404, 410, 451].contains(status) { return true }
        var underlying: NSError? = error as NSError
        for _ in 0..<6 {
            guard let value = underlying else { break }
            if value.domain == NSURLErrorDomain {
                let transient: Set<Int> = [NSURLErrorTimedOut, NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCancelled]
                if transient.contains(value.code) { return false }
            }
            underlying = value.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        let value = error as NSError
        let unsupported: Set<Int> = [AVError.fileFormatNotRecognized.rawValue, AVError.decoderNotFound.rawValue, AVError.contentIsNotAuthorized.rawValue, AVError.contentIsUnavailable.rawValue, AVError.noLongerPlayable.rawValue, AVError.failedToLoadMediaData.rawValue, AVError.operationNotSupportedForAsset.rawValue]
        return value.domain == AVFoundationErrorDomain && unsupported.contains(value.code)
    }
}
