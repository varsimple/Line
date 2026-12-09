import Foundation
import WebKit
import Security
import SwiftUI

struct VKCredentials: Codable {
    var token: String
    var userID: String
    var expires: Date
}

@MainActor final class VKClient: ObservableObject {
    @Published private(set) var connected = false
    @Published var authenticating = false
    @Published var authError: String?
    @Published private(set) var verification: VKVerification?
    @Published var verificationPresented = false
    @Published private(set) var verifying = false
    @Published private(set) var verificationError: String?
    var onVerificationCompleted: (() -> Void)?
    private var verificationRequest: (method: String, parameters: [String: String], account: String)?
    private var verifiedResponse: (method: String, parameters: [String: String], account: String, value: Any)?
    private var credentials: VKCredentials?
    private var refreshTask: Task<VKCredentials, Error>?
    private let session: URLSession
    let overview = OverviewState()
    let chartCache = ChartCache()
    var genreSources: [String: VKAlbum] = [:]
    var favoriteSourceCache: [String: Track] = [:]
    var ownMusicCache: (String, Date, [Track])?
    var lyricsCache: [String: String] = [:]
    var albumDetailsCache: [String: VKAlbum] = [:]
    private var nextRequestDate = Date.distantPast
    private let service = "com.varsimple.Line.vk"
    let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    var userID: String { credentials?.userID ?? "" }
    // Only the two explicitly authorized library mutations are allowed.
    private let allowedMethods: Set<String> = ["audio.add", "audio.delete", "audio.getLyrics", "audio.searchAlbums", "audio.searchPlaylists", "audio.getRecommendations", "audio.search", "audio.getById", "audio.get", "audio.getPlaylistById", "audio.getStreamMixAudios", "catalog.getAudio", "catalog.getAudioSearch", "catalog.getAudioArtist", "catalog.getSection"]
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        session = URLSession(configuration: config)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session", kSecReturnData as String: true]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data, let saved = try? JSONDecoder().decode(VKCredentials.self, from: data) {
            credentials = saved; connected = true
        }
    }
    private func persist(_ value: VKCredentials) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session"]
        let data = try JSONEncoder().encode(value)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw VKFailure.unavailable("Не удалось сохранить вход в ВК") }
        } else if status != errSecSuccess { throw VKFailure.unavailable("Не удалось сохранить вход в ВК") }
    }
    static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return fields.sorted(by: { $0.key < $1.key }).map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").data(using: .utf8)!
    }
    func finishLogin() async -> Bool {
        authenticating = true; authError = nil
        defer { authenticating = false }
        do { _ = try await refresh(); return true }
        catch { authError = error.localizedDescription; return false }
    }
    private func refresh() async throws -> VKCredentials {
        if let refreshTask { return try await refreshTask.value }
        let task = Task<VKCredentials, Error> {
            let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            for host in ["login.vk.ru", "login.vk.com"] {
                let relevant = cookies.filter { cookie in
                    let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return host == domain || host.hasSuffix("." + domain)
                }
                guard !relevant.isEmpty else { continue }
                var request = URLRequest(url: URL(string: "https://\(host)/?act=web_token")!)
                request.httpMethod = "POST"
                request.httpBody = Self.form(["version": "1", "app_id": "6287487", "access_token": ""])
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue(host.hasSuffix(".ru") ? "https://vk.ru" : "https://vk.com", forHTTPHeaderField: "Origin")
                request.setValue(host.hasSuffix(".ru") ? "https://vk.ru/" : "https://vk.com/", forHTTPHeaderField: "Referer")
                for (key, value) in HTTPCookie.requestHeaderFields(with: relevant) { request.setValue(value, forHTTPHeaderField: key) }
                let (data, response) = try await session.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      json["type"] as? String == "okay", let payload = json["data"] as? [String: Any],
                      let token = payload["access_token"] as? String, !token.isEmpty,
                      let user = payload["user_id"], !String(describing: user).isEmpty else { continue }
                let expiration = (payload["expires"] as? NSNumber)?.doubleValue ?? 3600
                let date = expiration > Date().timeIntervalSince1970 ? Date(timeIntervalSince1970: expiration) : Date().addingTimeInterval(max(expiration, 60))
                let result = VKCredentials(token: token, userID: String(describing: user), expires: date)
                if let previous = credentials?.userID, previous != result.userID {
                    verification = nil; verificationRequest = nil; verifiedResponse = nil; verificationPresented = false
                    ownMusicCache = nil; favoriteSourceCache.removeAll()
                }
                try persist(result); credentials = result; connected = true
                return result
            }
            connected = false
            throw VKFailure.login
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }
    func completeVerification(key: String? = nil, token: String? = nil, challengeID: UUID? = nil) async {
        guard let challenge = verification, let pending = verificationRequest, pending.account == userID, !verifying else { return }
        guard challengeID == nil || challengeID == challenge.id else { return }
        // An interactive CAPTCHA needs the token returned by its page. Retrying
        // without it invalidates the displayed challenge and creates a loop.
        if challenge.requiresToken, token?.isEmpty != false {
            verificationError = "Заверши проверку на странице ВК. Продолжение произойдёт автоматически."
            return
        }
        verifying = true; verificationError = nil
        defer { verifying = false }
        var proof: [String: String] = [:]
        if let key, !key.isEmpty, let sid = challenge.sid { proof = ["captcha_sid": sid, "captcha_key": key] }
        if let token, !token.isEmpty { proof["success_token"] = token }
        if let value = challenge.remixstlid { proof["remixstlid"] = value }
        do {
            let response = try await request(pending.method, pending.parameters, verification: proof)
            guard pending.account == userID else { return }
            verifiedResponse = (pending.method, pending.parameters, pending.account, response)
            ownMusicCache = nil
            verification = nil; verificationRequest = nil; verificationPresented = false
            onVerificationCompleted?()
        } catch {
            if let failure = error as? VKFailure, case .verificationRequired = failure {
                verificationError = "ВК запросил новую проверку. Выполни её и подтверди ещё раз."
            } else { verificationError = error.localizedDescription }
        }
    }
    private func isBlockedByVerification(_ method: String, _ parameters: [String: String]) -> Bool {
        guard verification != nil else { return false }
        // A library-sync CAPTCHA must not stop unrelated music reads/playback.
        return method == "audio.add" || method == "audio.delete" ||
            (verificationRequest?.method == method && verificationRequest?.parameters == parameters)
    }
    func request(_ method: String, _ parameters: [String: String] = [:], verification proof: [String: String]? = nil) async throws -> Any {
        guard allowedMethods.contains(method) else { throw VKFailure.unavailable("Эта операция ВК отключена в Line") }
        if proof == nil {
            if let result = verifiedResponse, result.method == method, result.parameters == parameters, result.account == userID {
                verifiedResponse = nil; return result.value
            }
            if isBlockedByVerification(method, parameters) { throw VKFailure.verificationRequired }
        }
        let mutation = method == "audio.add" || method == "audio.delete"
        let expectedAccount = userID
        var auth: VKCredentials
        if let saved = credentials, saved.expires > Date().addingTimeInterval(30) { auth = saved }
        else { auth = try await refresh() }
        let canRetry = !mutation
        for attempt in 0...2 {
            try Task.checkCancellation()
            if mutation, expectedAccount.isEmpty || auth.userID != expectedAccount {
                throw VKFailure.unavailable("Аккаунт ВК изменился. Открой синхронизацию снова.")
            }
            let start = max(Date(), nextRequestDate)
            nextRequestDate = start.addingTimeInterval(mutation ? 1.5 : 0.6)
            let delay = start.timeIntervalSinceNow
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            if proof == nil, isBlockedByVerification(method, parameters) { throw VKFailure.verificationRequired }
            var body = parameters
            if let proof { body.merge(proof) { _, value in value } }
            body["access_token"] = auth.token; body["v"] = "5.246"; body["client_id"] = "6287487"
            var request = URLRequest(url: URL(string: "https://api.vk.ru/method/\(method)")!)
            request.httpMethod = "POST"; request.httpBody = Self.form(body)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("https://vk.ru", forHTTPHeaderField: "Origin")
            request.setValue("https://vk.ru/", forHTTPHeaderField: "Referer")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw VKFailure.format }
            if http.statusCode == 401, attempt < 2 { auth = try await refresh(); continue }
            guard (200...299).contains(http.statusCode) else {
                if canRetry, attempt < 2, http.statusCode == 429 || (500...599).contains(http.statusCode) {
                    try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000); continue
                }
                if http.statusCode == 429 || (500...599).contains(http.statusCode) {
                    throw VKRequestFailure(method: method, code: http.statusCode, http: true)
                }
                throw VKFailure.unavailable(http.statusCode == 429 ? "Слишком много запросов. Попробуй чуть позже." : "ВК временно недоступен (\(http.statusCode))")
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw VKFailure.format }
            if let error = json["error"] as? [String: Any] {
                let code = error["error_code"] as? Int ?? 0
                if code == 14 || code == 17 {
                    if verification == nil || proof != nil {
                        verification = VKVerification(error: error)
                        verificationRequest = (method, parameters, auth.userID)
                        verificationPresented = true
                    }
                    nextRequestDate = Date().addingTimeInterval(2)
                    throw VKFailure.verificationRequired
                }
                if code == 6 || code == 9 { nextRequestDate = max(nextRequestDate, Date().addingTimeInterval(5)) }
                if code == 5 {
                    if attempt < 2 { auth = try await refresh(); continue }
                    connected = false; throw VKFailure.login
                }
                if canRetry, attempt < 2, [1, 6, 9, 10].contains(code) {
                    try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000); continue
                }
                if [1, 6, 9, 10].contains(code) { throw VKRequestFailure(method: method, code: code) }
                if method == "audio.getById", [15, 200, 201, 202, 203].contains(code) { throw VKFailure.trackUnavailable }
                // Do not surface raw responses: they can contain credentials and request parameters.
                throw VKFailure.unavailable(code == 6 || code == 9 ? "ВК ограничил частоту запросов. Попробуй позже." : "ВК не предоставил данные (код \(code))")
            }
            guard let value = json["response"] else { throw VKFailure.format }
            return value
        }
        throw VKFailure.login
    }
}

struct VKLoginView: View {
    @EnvironmentObject var vk: VKClient
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var pageError: String?
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VKLoginBrowser(loading: $loading, error: $pageError, userAgent: vk.userAgent)
                if let message = pageError ?? vk.authError { Text(message).font(.footnote).foregroundStyle(.secondary).padding(12) }
                Button {
                    Task { if await vk.finishLogin() { dismiss() } }
                } label: {
                    HStack { if vk.authenticating { ProgressView().tint(.black) }; Text("Я вошёл — продолжить") }
                        .font(.headline).frame(maxWidth: .infinity).padding(16).foregroundStyle(.black).background(accent, in: Capsule())
                }.disabled(vk.authenticating).padding(16)
            }.background(appBackground).navigationTitle("Вход в ВК").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() } } }
                .overlay(alignment: .top) { if loading { ProgressView().padding(10).background(.regularMaterial, in: Capsule()) } }
        }
    }
}
struct VKLoginBrowser: UIViewRepresentable {
    @Binding var loading: Bool
    @Binding var error: String?
    var userAgent: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration(); configuration.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.customUserAgent = userAgent; web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: URL(string: "https://vk.ru/audio")!))
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) { context.coordinator.parent = self }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: VKLoginBrowser
        init(_ parent: VKLoginBrowser) { self.parent = parent }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { parent.loading = true; parent.error = nil }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.loading = false }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { parent.loading = false; if (error as NSError).code != NSURLErrorCancelled { parent.error = "Страница входа не загрузилась. Проверь подключение." } }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if url.absoluteString == "about:blank" { decisionHandler(.allow); return }
            let host = url.host?.lowercased() ?? ""
            let allowed = ["vk.ru", "vk.com", "vk.id", "vk.me"].contains { host == $0 || host.hasSuffix("." + $0) }
            decisionHandler(url.scheme == "https" && allowed ? .allow : .cancel)
        }
    }
}
