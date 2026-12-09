import Foundation
@main struct VerificationChecks {
    static func main() {
        let token = "captcha-result-test-token"
        let challenge = VKVerification(error: ["error_code": 14, "redirect_uri": "https://id.vk.com/not_robot_captcha?session_token=test", "remixstlid": NSNumber(value: UInt64(9069780796616521905))])
        precondition(challenge.requiresToken && challenge.redirect != nil)
        precondition(challenge.remixstlid == "9069780796616521905")
        precondition(VKVerification.resultToken(["token": token]) == token)
        precondition(VKVerification.resultToken(["handler": "VKCaptchaGetResult", "params": ["token": token]]) == token)
        precondition(VKVerification.resultToken("{\"success_token\":\"\(token)\"}") == token)
        precondition(VKVerification.resultToken(["type": "vk-sak-sdk", "handler": "VKCaptchaCloseCaptcha"]) == nil)
        precondition(VKVerification.resultToken(["params": ["requestId": token]]) == nil)
        for url in ["https://vk.com.evil.test", "http://id.vk.com", "https://evilvk.com"] { precondition(!VKVerification.trusted(URL(string: url)!)) }
        let legacy = VKVerification(error: ["error_code": 14, "captcha_sid": "123", "captcha_img": "https://api.vk.com/captcha.php"])
        precondition(!legacy.requiresToken && legacy.sid == "123" && legacy.image != nil)
        let security = VKVerification(error: ["error_code": 17, "redirect_uri": "https://vk.com/login"])
        precondition(!security.requiresToken)
        print("Verification checks passed")
    }
}
