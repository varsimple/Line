import Foundation

struct DeviceConnection: Codable, Equatable {
    enum State: String, Codable { case wifi, usb, unavailable, invalid }
    var state: State
    var checkedAt: Date
    var message: String
    var isWiFi: Bool { state == .wifi }

    static func parse(_ data: Data, expectedUDID: String, now: Date = Date()) throws -> DeviceConnection {
        let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let result = envelope["result"] as? [String: Any] ?? [:]
        let device = result["device"] as? [String: Any] ?? result
        let properties = device["properties"] as? [String: Any] ?? [:]
        let hardware = properties["hardware"] as? [String: Any] ?? device["hardwareProperties"] as? [String: Any] ?? [:]
        let connection = properties["connection"] as? [String: Any] ?? device["connectionProperties"] as? [String: Any] ?? [:]
        guard hardware["udid"] as? String == expectedUDID else {
            return DeviceConnection(state: .invalid, checkedAt: now, message: "Не удалось подтвердить выбранный iPhone")
        }
        let transport = (connection["transportType"] as? String ?? "").lowercased()
        let state = connection["state"] as? String ?? connection["tunnelState"] as? String ?? ""
        let paired = connection["pairingState"] as? String == "paired"
        if paired, state == "connected", transport == "localnetwork" {
            return DeviceConnection(state: .wifi, checkedAt: now, message: "iPhone доступен по Wi‑Fi")
        }
        if paired, state == "connected", ["wired", "usb"].contains(transport) {
            return DeviceConnection(state: .usb, checkedAt: now, message: "iPhone подключён по USB. Для проверки Wi‑Fi отключи кабель.")
        }
        return DeviceConnection(state: .unavailable, checkedAt: now, message: "iPhone не ответил по Wi‑Fi. Разблокируй его и проверь сеть.")
    }
}
