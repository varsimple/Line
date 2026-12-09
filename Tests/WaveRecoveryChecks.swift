import Foundation
@main struct Checks {
    static func main() {
        for code in [1, 6, 9, 10] { precondition(WaveRecoveryPolicy.transient(VKRequestFailure(method: "audio.getStreamMixAudios", code: code))) }
        for code in [3, 5, 15, 100] { precondition(!WaveRecoveryPolicy.transient(VKRequestFailure(method: "audio.getStreamMixAudios", code: code))) }
        for code in [429, 500, 503] { precondition(WaveRecoveryPolicy.transient(VKRequestFailure(method: "audio.getStreamMixAudios", code: code, http: true))) }
        precondition(!WaveRecoveryPolicy.transient(VKRequestFailure(method: "audio.getById", code: 404, http: true)))
        precondition(WaveRecoveryPolicy.transient(URLError(.notConnectedToInternet)))
        precondition(!WaveRecoveryPolicy.transient(URLError(.cancelled)))
        precondition(WaveRecoveryPolicy.delay(attempt: 0) == 3_000_000_000)
        precondition(WaveRecoveryPolicy.delay(attempt: 1) == 8_000_000_000)
        precondition(WaveRecoveryPolicy.delay(attempt: 2) == 20_000_000_000)
        precondition(WaveRecoveryPolicy.delay(attempt: 3) == nil)
        precondition(WaveRecoveryPolicy.delay(attempt: -1) == nil)
        print("Wave recovery checks passed: transient errors, cancellation, bounded backoff and permanent failures")
    }
}
