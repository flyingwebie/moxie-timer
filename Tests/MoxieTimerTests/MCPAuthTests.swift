import XCTest
@testable import MoxieTimer

@MainActor
final class MCPAuthTests: XCTestCase {
    func testSignInAsksForAccountAccess() {
        XCTAssertTrue(MCPAuth.scopes.split(separator: " ").contains("account:read"))
    }

    func testSignInSavedBeforeScopesWereRecordedNeedsReconnect() throws {
        let saved = Data(#"{"accessToken":"a","refreshToken":"r","expiresAt":0}"#.utf8)
        let tokens = try JSONDecoder().decode(MCPAuth.Tokens.self, from: saved)
        XCTAssertFalse(tokens.canReadAccount)
    }

    func testAccountAccessFollowsTheGrantedScopes() {
        func tokens(_ scope: String) -> MCPAuth.Tokens { .init(accessToken: "a", refreshToken: nil, expiresAt: .now, scope: scope) }
        XCTAssertTrue(tokens(MCPAuth.scopes).canReadAccount)
        XCTAssertTrue(tokens("time:read account:write").canReadAccount)
        XCTAssertFalse(tokens("time:read tasks:write").canReadAccount)
    }
}
