import Foundation
import Testing
@testable import SkillShelfCore

struct SkillsShUpdateCheckTests {
    @Test("Reports partial failures and preserves provenance for unchecked skills")
    func partialUpdateCheck() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-update-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubTreeFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = SkillsShClient(store: store, session: session)
        let lock = SkillsShLockFile(skills: [
            "current": SkillsShLockEntry(source: "example/available", skillFolderHash: "root"),
            "update": SkillsShLockEntry(
                source: "example/available", skillPath: "skills/update/SKILL.md", skillFolderHash: "installed"
            ),
            "missing": SkillsShLockEntry(
                source: "example/available", skillPath: "skills/missing/SKILL.md", skillFolderHash: "installed"
            ),
            "unavailable": SkillsShLockEntry(source: "example/unavailable", skillFolderHash: "installed"),
            "invalid": SkillsShLockEntry(source: "no-repository", skillFolderHash: "installed")
        ])
        try ZipArchiveWriter.writeDataAtomically(JSONEncoder().encode(lock), to: client.globalLockfilePath)
        let versions = SkillVersionStore(store: store)
        let previous = SkillVersionHistory(
            slug: "missing", provenance: SkillProvenance(upstreamHash: "last-success", checkedAt: "previous-check")
        )
        try versions.saveIndex(VersionIndexFile(skills: ["missing": previous]))

        let report = await client.checkForUpdatesReport()

        #expect(report.results.map(\.slug) == ["current", "update"])
        #expect(report.results.map(\.updateAvailable) == [false, true])
        #expect(report.failedSkillCount == 3)
        #expect(report.persistenceError == nil)
        let index = versions.loadIndex()
        #expect(index.skills["missing"] == previous)
        #expect(index.skills["update"]?.provenance.upstreamHash == "new-folder")
        #expect(index.skills["unavailable"] == nil)

        let failedOnly = await client.checkForUpdatesReport(slugs: ["UNAVAILABLE"])
        #expect(failedOnly.results.isEmpty)
        #expect(failedOnly.failedSkillCount == 1)
    }
}

private final class GitHubTreeFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let isAvailable = url.path == "/repos/example/available/git/trees/HEAD"
        let response = HTTPURLResponse(
            url: url, statusCode: isAvailable ? 200 : 503, httpVersion: "HTTP/1.1", headerFields: nil
        )!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if isAvailable {
            let tree = """
            {"sha":"root","tree":[{"path":"skills/update","type":"tree","sha":"new-folder"}]}
            """
            client.urlProtocol(self, didLoad: Data(tree.utf8))
        }
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
