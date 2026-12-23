import XCTest
@testable import Guigui

private final class ActionResponse: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let data = Data((url.lastPathComponent == "02.webp" ? "abc" : "bad").utf8)
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class ActionPackTests: XCTestCase {
    private let idle = GuiguiActionCatalog.Item(id: "01", size: nil, sha256: nil)
    private let extra = GuiguiActionCatalog.Item(id: "02", size: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    private func create(_ items: [GuiguiActionCatalog.Item], at directory: URL) -> GuiguiActionPack {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ActionResponse.self]
        return GuiguiActionPack(catalog: .init(sourceRevision: "test", actions: items), root: directory,
                                server: URL(string: "https://example.invalid"), session: URLSession(configuration: config))
    }

    func testInstallRelaunchAndRemove() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pack = create([idle, extra], at: dir)
        XCTAssertEqual(pack.availableIDs, ["01"])
        XCTAssertNil(pack.clipURL("02"))
        await pack.start()?.value
        XCTAssertNil(pack.issue)
        XCTAssertTrue(pack.isInstalled)
        let file = try XCTUnwrap(pack.clipURL("02"))
        XCTAssertEqual(try Data(contentsOf: file), Data("abc".utf8))
        let reopened = create([idle, extra], at: dir)
        XCTAssertEqual(reopened.availableIDs, ["01", "02"])
        reopened.remove()
        XCTAssertEqual(reopened.availableIDs, ["01"])
        XCTAssertNotNil(reopened.clipURL("01"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testBadDigestDoesNotExposePartialPack() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let items = [idle, extra, .init(id: "03", size: 3, sha256: extra.sha256)]
        let pack = create(items, at: dir)
        await pack.start()?.value
        XCTAssertNotNil(pack.issue)
        XCTAssertEqual(pack.downloaded, 3)
        XCTAssertEqual(pack.availableIDs, ["01"])
        let reopened = create(items, at: dir)
        XCTAssertFalse(reopened.isInstalled)
        XCTAssertEqual(reopened.downloaded, 3)
        XCTAssertNil(reopened.clipURL("02"))
    }
}
