import Testing
@testable import LineLearnerCore

@Suite("Browser sign-in")
struct SignInTests {
    @Test func challengeMatchesThePKCEStandard() {
        // The worked example in RFC 7636, appendix B.
        #expect(SignInCode.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func verifiersAreFreshAndURLSafe() {
        let a = SignInCode.verifier(), b = SignInCode.verifier()
        #expect(a != b)
        #expect(a.count == 43)
        #expect(a.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }

    @Test func readsTheCodeTheBrowserBringsBack() {
        let request = "GET /callback?code=abc%20123&state=xyz HTTP/1.1\r\nHost: localhost:51423\r\n\r\n"
        #expect(SignInCode.query(fromRequest: request) == ["code": "abc 123", "state": "xyz"])
        #expect(SignInCode.query(fromRequest: "GET /callback HTTP/1.1\r\n\r\n") == [:])
    }

    @Test func otherRequestsAreNotTheCallback() {
        #expect(SignInCode.query(fromRequest: "GET /favicon.ico HTTP/1.1\r\n\r\n") == nil)
        #expect(SignInCode.query(fromRequest: "POST /callback?code=abc HTTP/1.1\r\n\r\n") == nil)
        #expect(SignInCode.query(fromRequest: "") == nil)
    }
}
