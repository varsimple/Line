import SwiftUI
import WebKit

struct VKVerificationView: View {
    @EnvironmentObject var vk: VKClient
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var result: (id: UUID, token: String)?
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("ВК просит проверку безопасности. Пройди её здесь — очередь любимых треков сохранена.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                if let challenge = vk.verification {
                    if let redirect = challenge.redirect {
                        VKVerificationWeb(url: redirect, userAgent: vk.userAgent) { token in
                            result = (challenge.id, token)
                            Task { await vk.completeVerification(token: token, challengeID: challenge.id) }
                        }.id(challenge.id)
                        Button("Продолжить") {
                            Task { await vk.completeVerification(token: result?.id == challenge.id ? result?.token : nil, challengeID: challenge.id) }
                        }.disabled(vk.verifying || (challenge.requiresToken && result?.id != challenge.id))
                    } else if let image = challenge.image {
                        Spacer()
                        AsyncImage(url: image) { image in image.resizable().scaledToFit() } placeholder: { ProgressView() }.frame(maxHeight: 160)
                        TextField("Символы с картинки", text: $key).textFieldStyle(.roundedBorder).textInputAutocapitalization(.never).autocorrectionDisabled().padding(.horizontal)
                        Button("Подтвердить") { Task { await vk.completeVerification(key: key.trimmingCharacters(in: .whitespacesAndNewlines)) } }.buttonStyle(.borderedProminent).disabled(key.isEmpty || vk.verifying)
                        Spacer()
                    } else {
                        ContentUnavailableView("Нужна проверка ВК", systemImage: "person.crop.circle.badge.exclamationmark", description: Text("ВК не прислал страницу проверки. Зайди в свой аккаунт в приложении ВК, затем нажми «Продолжить»."))
                        Button("Продолжить") { Task { await vk.completeVerification() } }.disabled(vk.verifying)
                    }
                }
                if vk.verifying { ProgressView("Продолжаем запрос…") }
                if let error = vk.verificationError { Text(error).font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
            }.padding(.vertical).background(appBackground).navigationTitle("Проверка ВК").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Позже") { dismiss() } } }
        }.preferredColorScheme(.dark).tint(accent)
    }
}
private struct VKVerificationWeb: UIViewRepresentable {
    var url: URL
    var userAgent: String
    var onToken: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.add(context.coordinator, name: "lineVerification")
        // VK detects this native bridge before choosing how to deliver the result.
        config.userContentController.add(context.coordinator, name: "VKCaptchaGetResult")
        let script = """
        window.addEventListener('message', function(event) {
            try {
                let host = new URL(event.origin).hostname;
                if (!['vk.com','vk.ru','vk.id'].some(x => host === x || host.endsWith('.' + x))) return;
                let data = typeof event.data === 'string' ? JSON.parse(event.data) : event.data;
                function findToken(value, depth) {
                    if (!value || typeof value !== 'object' || depth > 3) return null;
                    let token = value.success_token || value.successToken || value.token;
                    if (typeof token === 'string' && token.length > 10) return token;
                    return findToken(value.data, depth + 1) || findToken(value.response, depth + 1) || findToken(value.params, depth + 1);
                }
                let token = findToken(data, 0);
                if (token) window.webkit.messageHandlers.lineVerification.postMessage(token);
            } catch (_) {}
        });
        """
        config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = userAgent; web.navigationDelegate = context.coordinator; web.uiDelegate = context.coordinator
        web.load(URLRequest(url: url)); return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil
        web.configuration.userContentController.removeScriptMessageHandler(forName: "lineVerification")
        web.configuration.userContentController.removeScriptMessageHandler(forName: "VKCaptchaGetResult")
    }
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        var onToken: (String) -> Void
        init(onToken: @escaping (String) -> Void) { self.onToken = onToken }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            let origin = message.frameInfo.securityOrigin
            guard origin.protocol == "https", let url = URL(string: "https://" + origin.host), VKVerification.trusted(url) else { return }
            if let token = VKVerification.resultToken(message.body) { onToken(token) }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            if VKVerification.trusted(url),
               let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let token = components.queryItems?.first(where: { $0.name == "success_token" })?.value, !token.isEmpty {
                onToken(token); decisionHandler(.cancel); return
            }
            decisionHandler(VKVerification.trusted(url) || url.absoluteString == "about:blank" ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url, VKVerification.trusted(url) { webView.load(navigationAction.request) }
            return nil
        }
    }
}
