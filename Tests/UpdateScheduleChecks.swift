import Foundation

@main struct UpdateScheduleChecks {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let oldExpiry = now.addingTimeInterval(6 * 86400)
        precondition(!UpdateSchedule.profileWasRenewed(expiration: nil, previous: nil, now: now))
        precondition(!UpdateSchedule.profileWasRenewed(expiration: now.addingTimeInterval(86400), previous: nil, now: now))
        precondition(!UpdateSchedule.profileWasRenewed(expiration: oldExpiry, previous: oldExpiry, now: now))
        precondition(UpdateSchedule.profileWasRenewed(expiration: now.addingTimeInterval(7 * 86400), previous: oldExpiry, now: now))
        var schedule = UpdateSchedule(now: now)
        precondition(!schedule.isDue(at: now))
        precondition(schedule.isDue(at: now.addingTimeInterval(UpdateSchedule.interval)))
        schedule.enabled = false
        precondition(!schedule.isDue(at: now.addingTimeInterval(10 * UpdateSchedule.interval)))
        schedule.enabled = true
        schedule.failed(at: now, message: "offline")
        precondition(!schedule.isDue(at: now.addingTimeInterval(899)))
        precondition(schedule.isDue(at: now.addingTimeInterval(900)))
        schedule.succeeded(at: now, expiration: now.addingTimeInterval(7 * 86400))
        precondition(schedule.nextUpdate == now.addingTimeInterval(3 * 86400))
        precondition(schedule.lastError == nil && schedule.retryAfter == nil)
        let restored = try JSONDecoder().decode(UpdateSchedule.self, from: JSONEncoder().encode(schedule))
        precondition(restored.nextUpdate == schedule.nextUpdate && restored.enabled)
        print("Updater schedule checks passed: 3-day interval, disabled state, offline retry, success, persistence")
    }
}
