import AppKit

private struct UpdateFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}
private struct ProcessResult {
    var data: Data
    var status: Int32
}
final class LineUpdater: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private var timer: Timer?
    private var running = false
    private var checking = false
    private var stage = "Работает"
    private var schedule = UpdateSchedule()
    private var configuration: UpdaterConfiguration?
    private var connection: DeviceConnection?
    private let fileManager = FileManager.default
    private var support: URL { fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LineUpdater", isDirectory: true) }
    private var stateURL: URL { support.appendingPathComponent("schedule.json") }
    private var connectionURL: URL { support.appendingPathComponent("connection.json") }
    private var logURL: URL { fileManager.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/LineUpdater/update.log") }

    private let statusEntry = NSMenuItem(title: "Работает", action: nil, keyEquivalent: "")
    private let connectionEntry = NSMenuItem(title: "iPhone ещё не проверен", action: nil, keyEquivalent: "")
    private let nextEntry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let lastEntry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let expiryEntry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let errorEntry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var toggleEntry: NSMenuItem!
    private var updateEntry: NSMenuItem!
    private var checkEntry: NSMenuItem!
    private var panel: NSPanel?
    private let panelStatus = NSTextField(wrappingLabelWithString: "Работает")
    private let panelConnection = NSTextField(wrappingLabelWithString: "iPhone ещё не проверен")
    private let panelSchedule = NSTextField(wrappingLabelWithString: "")
    private let panelProgress = NSProgressIndicator()
    private var panelUpdate: NSButton?
    private var panelCheck: NSButton?

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? fileManager.createDirectory(at: support, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: stateURL), let state = try? JSONDecoder().decode(UpdateSchedule.self, from: data) { schedule = state }
        if let data = try? Data(contentsOf: connectionURL) { connection = try? JSONDecoder().decode(DeviceConnection.self, from: data) }
        reloadConfiguration()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        item.button?.setAccessibilityLabel("Line — обновление iPhone")
        let menu = NSMenu(); menu.autoenablesItems = false; menu.delegate = self
        for entry in [statusEntry, connectionEntry, nextEntry, lastEntry, expiryEntry, errorEntry] { entry.isEnabled = false }
        menu.addItem(NSMenuItem(title: "LINE", action: nil, keyEquivalent: ""))
        menu.addItem(statusEntry); menu.addItem(connectionEntry); menu.addItem(errorEntry); menu.addItem(.separator())
        toggleEntry = command("Автообновление каждые 3 дня", #selector(toggleEnabled))
        menu.addItem(toggleEntry); menu.addItem(nextEntry); menu.addItem(lastEntry); menu.addItem(expiryEntry); menu.addItem(.separator())
        checkEntry = command("Проверить iPhone по Wi‑Fi", #selector(checkPhoneNow))
        updateEntry = command("Обновить приложение сейчас", #selector(updateNow))
        menu.addItem(checkEntry); menu.addItem(updateEntry)
        menu.addItem(command("Открыть статус", #selector(openStatus)))
        menu.addItem(command("Открыть журнал", #selector(openLog)))
        item.menu = menu
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(receiveManualUpdate(_:)), name: Notification.Name("com.varsimple.LineUpdater.updateNow"), object: nil)
        center.addObserver(self, selector: #selector(receiveCheck(_:)), name: Notification.Name("com.varsimple.LineUpdater.checkPhone"), object: nil)
        persist(); refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.checkSchedule() }
        checkSchedule()
    }
    private func command(_ title: String, _ selector: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: selector, keyEquivalent: ""); entry.target = self; return entry
    }
    func menuWillOpen(_ menu: NSMenu) { refresh() }
    private func reloadConfiguration() {
        if let data = try? Data(contentsOf: support.appendingPathComponent("config.json")) { configuration = try? JSONDecoder().decode(UpdaterConfiguration.self, from: data) }
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(schedule) { try? data.write(to: stateURL, options: .atomic) }
        if let connection, let data = try? JSONEncoder().encode(connection) { try? data.write(to: connectionURL, options: .atomic) }
    }
    private func formatted(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "ru_RU"); formatter.dateFormat = "dd.MM.yyyy, HH:mm"
        return formatter.string(from: date)
    }
    private func refresh() {
        guard item != nil else { return }
        let busy = running || checking
        let status = busy ? stage : schedule.lastError != nil ? "Ошибка обновления — смотри подробности" : schedule.enabled ? "Работает" : "Автообновление выключено"
        let phone = checking ? "Проверяю подключение iPhone…" : connection.map { $0.message + " · " + formatted($0.checkedAt) } ?? "iPhone ещё не проверен"
        let next = schedule.enabled ? "Следующее: " + formatted(max(schedule.nextUpdate, schedule.retryAfter ?? .distantPast)) : "Следующее: при включении"
        statusEntry.title = status; connectionEntry.title = phone
        errorEntry.title = schedule.lastError ?? ""; errorEntry.isHidden = schedule.lastError == nil || busy
        toggleEntry.state = schedule.enabled ? .on : .off
        nextEntry.title = next
        lastEntry.title = schedule.lastSuccess.map { "Обновлено: " + formatted($0) } ?? "Обновлений пока не было"
        expiryEntry.title = schedule.profileExpiration.map { "Подпись до: " + formatted($0) } ?? ""; expiryEntry.isHidden = schedule.profileExpiration == nil
        updateEntry.title = running ? "Обновляется…" : "Обновить приложение сейчас"; updateEntry.isEnabled = !busy
        checkEntry.title = checking ? "Проверяю iPhone…" : "Проверить iPhone по Wi‑Fi"; checkEntry.isEnabled = !busy
        item.button?.title = busy ? "" : "L"
        item.button?.image = busy ? NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: stage) : nil
        item.button?.toolTip = "Line — " + status
        panelStatus.stringValue = busy ? stage : schedule.lastError ?? status
        panelConnection.stringValue = phone
        panelSchedule.stringValue = next
        panelUpdate?.isEnabled = !busy; panelCheck?.isEnabled = !busy
        if busy { panelProgress.startAnimation(nil) } else { panelProgress.stopAnimation(nil) }
        let snapshot: [String: Any] = ["running": running, "checking": checking, "stage": stage, "enabled": schedule.enabled, "connection": connection?.state.rawValue ?? "unknown", "connectionMessage": connection?.message ?? "", "lastError": schedule.lastError ?? "", "checked": ISO8601DateFormatter().string(from: Date())]
        if let data = try? JSONSerialization.data(withJSONObject: snapshot, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: support.appendingPathComponent("status.json"), options: .atomic) }
    }
    @objc private func openStatus() {
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 330), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Line Updater"; window.isReleasedWhenClosed = false
            let title = NSTextField(labelWithString: "Line · обновление iPhone"); title.font = .systemFont(ofSize: 20, weight: .semibold)
            panelStatus.preferredMaxLayoutWidth = 396; panelConnection.preferredMaxLayoutWidth = 396
            panelStatus.widthAnchor.constraint(lessThanOrEqualToConstant: 396).isActive = true
            panelConnection.widthAnchor.constraint(lessThanOrEqualToConstant: 396).isActive = true
            panelStatus.font = .systemFont(ofSize: 14, weight: .medium)
            panelConnection.font = .systemFont(ofSize: 12); panelConnection.textColor = .secondaryLabelColor
            panelSchedule.font = .systemFont(ofSize: 12); panelSchedule.textColor = .secondaryLabelColor
            panelProgress.style = .spinning; panelProgress.controlSize = .small; panelProgress.isDisplayedWhenStopped = false
            let progressRow = NSStackView(views: [panelProgress, panelStatus]); progressRow.orientation = .horizontal; progressRow.spacing = 12
            let check = NSButton(title: "Проверить iPhone по Wi‑Fi", target: self, action: #selector(checkPhoneNow)); check.bezelStyle = .rounded; panelCheck = check
            let update = NSButton(title: "Обновить сейчас", target: self, action: #selector(updateNow)); update.bezelStyle = .rounded; panelUpdate = update
            let buttons = NSStackView(views: [check, update]); buttons.orientation = .horizontal; buttons.spacing = 10
            let log = NSButton(title: "Открыть журнал", target: self, action: #selector(openLog)); log.bezelStyle = .rounded
            let stack = NSStackView(views: [title, progressRow, panelConnection, panelSchedule, buttons, log]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14; stack.translatesAutoresizingMaskIntoConstraints = false
            window.contentView?.addSubview(stack)
            if let content = window.contentView { NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22), stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22), stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -18)]) }
            window.center(); panel = window
        }
        refresh(); panel?.makeKeyAndOrderFront(nil); NSApplication.shared.activate(ignoringOtherApps: true)
    }
    @objc private func toggleEnabled() { schedule.enabled.toggle(); persist(); refresh(); checkSchedule() }
    @objc private func openLog() { NSWorkspace.shared.open(logURL) }
    @objc private func updateNow() { openStatus(); beginUpdate() }
    @objc private func receiveManualUpdate(_ notification: Notification) { updateNow() }
    @objc private func receiveCheck(_ notification: Notification) { checkPhoneNow() }
    private func checkSchedule() { if schedule.isDue(at: Date()), !running, !checking { beginUpdate() } }
    private func setStage(_ text: String) { DispatchQueue.main.async { self.stage = text; self.refresh() } }
    @objc private func checkPhoneNow() {
        openStatus()
        guard !running, !checking else { return }
        reloadConfiguration()
        guard let configuration else { panelStatus.stringValue = "Не найдены настройки проекта"; return }
        checking = true; stage = "Проверяю iPhone по Wi‑Fi…"; refresh()
        DispatchQueue.global(qos: .utility).async {
            let report = self.probeDevice(configuration)
            DispatchQueue.main.async {
                self.checking = false; self.connection = report; self.stage = report.message
                self.persist(); self.refresh()
                // A manual connection check does not alter the update/retry schedule.
                self.panelStatus.stringValue = report.isWiFi ? "Можно обновлять приложение" : report.message
            }
        }
    }
    private func probeDevice(_ configuration: UpdaterConfiguration) -> DeviceConnection {
        let output = support.appendingPathComponent("device-probe-" + UUID().uuidString + ".json")
        defer { try? fileManager.removeItem(at: output) }
        do {
            // Actively establish the tunnel. A discovery list can say "disconnected" for a reachable paired phone.
            _ = try run("/usr/bin/xcrun", ["devicectl", "device", "info", "details", "--device", configuration.deviceUDID, "--json-output", output.path, "--timeout", "20", "--quiet"], log: nil, timeout: 25)
            return try DeviceConnection.parse(Data(contentsOf: output), expectedUDID: configuration.deviceUDID)
        } catch {
            return DeviceConnection(state: .unavailable, checkedAt: Date(), message: "iPhone не ответил по Wi‑Fi. Разблокируй его и проверь сеть.")
        }
    }
    private func beginUpdate() {
        guard !running, !checking else { return }
        reloadConfiguration()
        guard let configuration else { schedule.failed(at: Date(), message: "Не найдены настройки проекта"); persist(); refresh(); return }
        running = true; stage = "Проверяю подключение iPhone…"; refresh()
        let support = self.support, logURL = self.logURL
        let previousExpiration = schedule.profileExpiration
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Обновление Line на iPhone")
        DispatchQueue.global(qos: .utility).async {
            var expiration: Date?
            do {
                try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                _ = FileManager.default.createFile(atPath: logURL.path, contents: Data("Line update: \(Date())\n".utf8))
                let report = self.probeDevice(configuration)
                DispatchQueue.main.async { self.connection = report; self.persist(); self.refresh() }
                guard report.isWiFi else { throw UpdateFailure(message: report.message + " Повтор через 15 минут.") }
                let project = URL(fileURLWithPath: configuration.projectRoot).appendingPathComponent("Line.xcodeproj")
                guard FileManager.default.fileExists(atPath: project.path) else { throw UpdateFailure(message: "Не найдена папка проекта Line") }
                self.setStage("Собираю и подписываю…")
                // Do not reuse a signed build or an old matching provisioning profile.
                let build = support.appendingPathComponent("Build-" + UUID().uuidString)
                defer { try? self.fileManager.removeItem(at: build) }
                let profiles = try self.temporarilyRemoveProfiles(configuration)
                defer {
                    for (original, backup) in profiles {
                        if !self.fileManager.fileExists(atPath: original.path) { try? backup.write(to: original, options: .atomic) }
                    }
                }
                _ = try self.run("/usr/bin/xcrun", ["xcodebuild", "-project", project.path, "-scheme", "Line", "-configuration", "Debug", "-destination", "id=" + configuration.deviceUDID, "-derivedDataPath", build.path, "DEVELOPMENT_TEAM=" + configuration.teamID, "CODE_SIGN_STYLE=Automatic", "PRODUCT_BUNDLE_IDENTIFIER=" + configuration.bundleID, "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration", "build"], log: logURL, timeout: 900)
                let app = build.appendingPathComponent("Build/Products/Debug-iphoneos/Line.app")
                let profile = app.appendingPathComponent("embedded.mobileprovision")
                if FileManager.default.fileExists(atPath: profile.path) {
                    let result = try self.run("/usr/bin/security", ["cms", "-D", "-i", profile.path], log: nil, timeout: 15)
                    if let plist = try? PropertyListSerialization.propertyList(from: result.data, format: nil) as? [String: Any] { expiration = plist["ExpirationDate"] as? Date }
                }
                guard UpdateSchedule.profileWasRenewed(expiration: expiration, previous: previousExpiration, now: Date()) else {
                    throw UpdateFailure(message: "Apple не выдала профиль с достаточным сроком действия. Открой Xcode → Settings → Accounts и проверь учётную запись. Старый профиль не считается продлением.")
                }
                _ = try self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], log: logURL, timeout: 30)
                self.setStage("Устанавливаю по Wi‑Fi…")
                _ = try self.run("/usr/bin/xcrun", ["devicectl", "device", "install", "app", "--device", configuration.deviceUDID, app.path], log: logURL, timeout: 180)
                let profileExpiration = expiration
                DispatchQueue.main.async {
                    self.running = false; self.stage = "Приложение обновлено"; self.schedule.succeeded(at: Date(), expiration: profileExpiration)
                    self.persist(); self.refresh(); self.panelStatus.stringValue = "Приложение обновлено на iPhone"
                    ProcessInfo.processInfo.endActivity(activity)
                }
            } catch {
                let message = (error as? UpdateFailure)?.message ?? "Ошибка обновления — подробности в журнале"
                DispatchQueue.main.async {
                    self.running = false; self.stage = message; self.schedule.failed(at: Date(), message: message)
                    self.persist(); self.refresh(); ProcessInfo.processInfo.endActivity(activity)
                }
            }
        }
    }
    private func temporarilyRemoveProfiles(_ configuration: UpdaterConfiguration) throws -> [(URL, Data)] {
        let home = fileManager.homeDirectoryForCurrentUser
        let directories = ["Library/MobileDevice/Provisioning Profiles", "Library/Developer/Xcode/UserData/Provisioning Profiles"]
        var removed: [(URL, Data)] = []
        do {
            for directory in directories {
                let folder = home.appendingPathComponent(directory)
                for url in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "mobileprovision" {
                    guard let result = try? run("/usr/bin/security", ["cms", "-D", "-i", url.path], log: nil, timeout: 15),
                          let plist = try PropertyListSerialization.propertyList(from: result.data, format: nil) as? [String: Any],
                          let teams = plist["TeamIdentifier"] as? [String], teams.contains(configuration.teamID),
                          let devices = plist["ProvisionedDevices"] as? [String], devices.contains(configuration.deviceUDID),
                          let entitlements = plist["Entitlements"] as? [String: Any],
                          entitlements["get-task-allow"] as? Bool == true,
                          let appID = entitlements["application-identifier"] as? String,
                          appID == configuration.teamID + "." + configuration.bundleID else { continue }
                    let data = try Data(contentsOf: url)
                    try fileManager.removeItem(at: url); removed.append((url, data))
                }
            }
            return removed
        } catch {
            for (url, data) in removed { try? data.write(to: url, options: .atomic) }
            throw error
        }
    }
    private func run(_ executable: String, _ arguments: [String], log: URL?, timeout: TimeInterval) throws -> ProcessResult {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment; environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"; process.environment = environment
        let pipe = Pipe()
        let handle: FileHandle?
        if let log { handle = try FileHandle(forWritingTo: log); try handle?.seekToEnd(); process.standardOutput = handle; process.standardError = handle }
        else { handle = nil; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice }
        defer { try? handle?.close() }
        try process.run()
        let timeoutWork = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
        let data = log == nil ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit(); timeoutWork.cancel()
        guard process.terminationStatus == 0 else {
            throw UpdateFailure(message: arguments.first == "xcodebuild" ? "Ошибка сборки или подписи — открой журнал" : "Не удалось выполнить операцию. Открой журнал.")
        }
        return ProcessResult(data: data, status: process.terminationStatus)
    }
}

@main struct UpdaterMain {
    static func main() {
        let command = CommandLine.arguments.contains("--check-device") ? "checkPhone" : CommandLine.arguments.contains("--update-now") ? "updateNow" : nil
        if let command { DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.varsimple.LineUpdater." + command), object: nil, userInfo: nil, deliverImmediately: true); return }
        let application = NSApplication.shared
        let updater = LineUpdater(); application.delegate = updater; application.setActivationPolicy(.accessory); application.run()
    }
}
