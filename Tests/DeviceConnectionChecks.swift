import Foundation

@main struct DeviceConnectionChecks {
    static func main() throws {
        let udid = "TEST-DEVICE-0001"
        func parse(_ result: [String: Any]) throws -> DeviceConnection {
            try DeviceConnection.parse(JSONSerialization.data(withJSONObject: ["result": result]), expectedUDID: udid)
        }
        func expect(_ result: [String: Any], _ state: DeviceConnection.State) throws {
            let report = try parse(result)
            precondition(report.state == state)
        }
        let modern: [String: Any] = ["properties": ["hardware": ["udid": udid], "connection": ["state": "connected", "transportType": "localNetwork", "pairingState": "paired"]]]
        try expect(modern, .wifi)
        try expect(["device": modern], .wifi)
        let legacy: [String: Any] = ["hardwareProperties": ["udid": udid], "connectionProperties": ["tunnelState": "connected", "transportType": "localNetwork", "pairingState": "paired"]]
        try expect(legacy, .wifi)
        let usb: [String: Any] = ["properties": ["hardware": ["udid": udid], "connection": ["state": "connected", "transportType": "wired", "pairingState": "paired"]]]
        try expect(usb, .usb)
        let stale: [String: Any] = ["properties": ["hardware": ["udid": udid], "connection": ["state": "disconnected", "transportType": "localNetwork", "pairingState": "paired"]]]
        try expect(stale, .unavailable)
        try expect([:], .invalid)
        let wrong: [String: Any] = ["properties": ["hardware": ["udid": "ANOTHER-DEVICE"], "connection": ["state": "connected", "transportType": "localNetwork", "pairingState": "paired"]]]
        try expect(wrong, .invalid)
        print("Device connection checks passed: modern/legacy response, active Wi-Fi, USB, stale state, wrong identity")
    }
}
