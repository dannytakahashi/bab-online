import XCTest
@testable import BAB_Online

/// Which server a build talks to (ServerConfig): a Debug Mac build is the simulator's peer, the
/// owner's local server on localhost:3000, never production by accident; a `-serverURL` launch
/// argument (a plain http(s) localhost origin) points it at an agent's own server; anything else
/// is ignored. The launch arguments are UserDefaults' argument domain, set here as a launch
/// would set it and put back afterwards.
final class ServerConfigTests: XCTestCase {
    private var arguments: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    }

    override func tearDown() {
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        super.tearDown()
    }

    /// Launched as `<app> <args>`: the argument domain holds these and nothing else.
    private func launch(_ args: [String: Any]) {
        UserDefaults.standard.setVolatileDomain(args, forName: UserDefaults.argumentDomain)
        UserDefaults.standard.removeObject(forKey: "serverURL")  // only the launch argument counts
    }

    /// What this build talks to with no argument.
    private var expectedDefault: String {
        #if targetEnvironment(simulator) || (os(macOS) && DEBUG)
        "http://localhost:3000"
        #else
        "https://babonline.io"
        #endif
    }

    func testTheDefaultWithNoArgument() {
        launch([:])
        XCTAssertEqual(ServerConfig.baseURL, expectedDefault)
        #if os(macOS) && DEBUG
        XCTAssertEqual(ServerConfig.baseURL, "http://localhost:3000", "a Debug Mac build is the owner's dev server, never production")
        #endif
    }

    #if DEBUG
    func testServerURLOverridesIt() {
        launch(["serverURL": "http://localhost:38123"])
        XCTAssertEqual(ServerConfig.baseURL, "http://localhost:38123")
        launch(["serverURL": "http://127.0.0.1:38123/"])
        XCTAssertEqual(ServerConfig.baseURL, "http://127.0.0.1:38123")
    }

    func testAnythingButALocalOriginIsIgnored() {
        for raw in ["https://babonline.io", "http://example.com:3000", "http://localhost:38123/socket", "ftp://localhost",
                    "http://user@localhost:38123", "localhost:38123", ""] {
            launch(["serverURL": raw])
            XCTAssertEqual(ServerConfig.baseURL, expectedDefault, raw)
        }
    }
    #endif
}
