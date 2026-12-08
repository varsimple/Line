import Foundation

struct UpdateSchedule: Codable {
    static let interval: TimeInterval = 3 * 24 * 60 * 60
    static func profileWasRenewed(expiration: Date?, previous: Date?, now: Date) -> Bool {
        guard let expiration, expiration > now.addingTimeInterval(interval + 12 * 60 * 60) else { return false }
        return previous.map { expiration > $0 } ?? true
    }
    var enabled = true
    var nextUpdate: Date
    var lastSuccess: Date?
    var lastAttempt: Date?
    var retryAfter: Date?
    var lastError: String?
    var profileExpiration: Date?
    init(now: Date = Date()) { nextUpdate = now.addingTimeInterval(Self.interval) }
    func isDue(at now: Date) -> Bool {
        enabled && now >= nextUpdate && now >= (retryAfter ?? .distantPast)
    }
    mutating func succeeded(at now: Date, expiration: Date?) {
        lastSuccess = now; lastAttempt = now; lastError = nil; retryAfter = nil; profileExpiration = expiration
        nextUpdate = now.addingTimeInterval(Self.interval)
        if let expiration, expiration > now {
            nextUpdate = min(nextUpdate, max(now.addingTimeInterval(60 * 60), expiration.addingTimeInterval(-12 * 60 * 60)))
        }
    }
    mutating func failed(at now: Date, message: String) {
        lastAttempt = now; lastError = message; nextUpdate = min(nextUpdate, now); retryAfter = now.addingTimeInterval(15 * 60)
    }
}
struct UpdaterConfiguration: Codable {
    var projectRoot: String
    var teamID: String
    var deviceUDID: String
    var bundleID: String
}
