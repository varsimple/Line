import Foundation

// Keep only the method and public error code, never request parameters or tokens.
struct VKRequestFailure: LocalizedError {
    var method: String
    var code: Int
    var http = false
    var errorDescription: String? {
        if http { return "ВК временно недоступен (HTTP \(code))" }
        if code == 6 || code == 9 { return "ВК ограничил частоту запросов. Повторим позже." }
        return "Временный сбой сервиса ВК (код \(code)). Попробуем ещё раз."
    }
}
enum WaveRecoveryPolicy {
    static func transient(_ error: Error) -> Bool {
        if let failure = error as? VKRequestFailure {
            return failure.http ? failure.code == 429 || (500...599).contains(failure.code) : [1, 6, 9, 10].contains(failure.code)
        }
        let error = error as NSError
        return error.domain == NSURLErrorDomain && [NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed, NSURLErrorNotConnectedToInternet].contains(error.code)
    }
    static func delay(attempt: Int) -> UInt64? {
        let seconds: [UInt64] = [3, 8, 20]
        guard seconds.indices.contains(attempt) else { return nil }
        return seconds[attempt] * 1_000_000_000
    }
}
