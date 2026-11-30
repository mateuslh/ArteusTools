import XCTest
@testable import ArteusTools

final class InstagramImportTests: XCTestCase {
    private func snapshot(_ day: Int, followers: [String] = [], following: [String] = [], scope: IGImportScope = .both) -> IGSnapshot {
        IGSnapshot(id: UUID(), date: Date(timeIntervalSince1970: Double(day) * 86_400), importedAt: Date(),
                   sourceName: "Teste", followers: followers.map { IGAccount(username: $0, since: nil) },
                   following: following.map { IGAccount(username: $0, since: nil) }, importedScope: scope)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ig-tests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func json(_ users: [String]) throws -> Data {
        try JSONSerialization.data(withJSONObject: users.map { ["string_list_data": [["value": $0, "timestamp": 0]]] })
    }

    func testFollowersOnlyPreservesFollowingWithoutFalseUnfollows() {
        let baseline = snapshot(1, followers: ["ana", "bia"], following: ["caio"])
        let update = snapshot(2, followers: ["ana", "duda"], scope: .followers)
        let insights = IGInsights(snapshots: [baseline, update])
        XCTAssertEqual(insights.currentFollowing, ["caio"])
        XCTAssertEqual(insights.latest?.followingDate, baseline.date)
        XCTAssertEqual(insights.latestChange?.lostFollowers, ["bia"])
        XCTAssertEqual(insights.latestChange?.gainedFollowers, ["duda"])
        XCTAssertTrue(insights.events(.stoppedFollowing).isEmpty)
    }

    func testFollowingOnlyPreservesFollowersAndUsesActualCollectionDate() {
        let baseline = snapshot(1, followers: ["ana"], following: ["caio"])
        let followers = snapshot(2, followers: ["ana", "bia"], scope: .followers)
        let following = snapshot(3, following: ["duda"], scope: .following)
        let insights = IGInsights(snapshots: [baseline, followers, following])
        XCTAssertEqual(insights.currentFollowers, ["ana", "bia"])
        XCTAssertEqual(insights.events(.stoppedFollowing).first?.username, "caio")
        XCTAssertEqual(insights.events(.stoppedFollowing).first?.fromDate, baseline.date)
        XCTAssertEqual(insights.latest?.followersDate, followers.date)
    }

    func testFirstCollectionOfMissingListDoesNotCreateFalseChanges() {
        let first = snapshot(1, followers: ["ana", "bia"], scope: .followers)
        let second = snapshot(2, following: ["ana"], scope: .following)
        let firstInsights = IGInsights(snapshots: [first])
        XCTAssertFalse(firstInsights.latest!.hasBothLists)
        XCTAssertTrue(firstInsights.fans.isEmpty)
        XCTAssertTrue(firstInsights.notFollowingBack.isEmpty)
        XCTAssertEqual(firstInsights.series.first?.fans, 0)
        XCTAssertFalse(firstInsights.person("ana").followingKnown)
        let combined = IGInsights(snapshots: [first, second])
        XCTAssertTrue(combined.events.isEmpty)
        XCTAssertNil(combined.latestChange)
        XCTAssertTrue(combined.latest!.hasBothLists)
        XCTAssertEqual(combined.fans.map(\.username), ["bia"])
    }

    func testOutOfOrderImportsResolveListsChronologically() {
        let first = snapshot(1, followers: ["ana"], following: ["bia"])
        let middle = snapshot(2, following: ["caio"], scope: .following)
        let latest = snapshot(3, followers: ["duda"], scope: .followers)
        let insights = IGInsights(snapshots: [latest, first, middle])
        XCTAssertEqual(insights.currentFollowing, ["caio"])
        XCTAssertEqual(insights.currentFollowers, ["duda"])
        XCTAssertEqual(insights.events(.lostFollower).first?.fromDate, first.date)
    }

    func testDeletingOrRedatingPartialImportRecomputesInheritedLists() {
        let baseline = snapshot(1, followers: ["ana"], following: ["bia"])
        let middle = snapshot(2, following: ["caio"], scope: .following)
        let latest = snapshot(3, followers: ["duda"], scope: .followers)
        XCTAssertEqual(IGInsights(snapshots: [baseline, latest]).currentFollowing, ["bia"])
        var redated = middle
        redated.date = Date(timeIntervalSince1970: 4 * 86_400)
        let insights = IGInsights(snapshots: [baseline, redated, latest])
        XCTAssertEqual(insights.ordered[1].followingSet, ["bia"])
        XCTAssertEqual(insights.latest?.followerSet, ["duda"])
    }

    func testLegacySnapshotsDecodeWithoutNewMetadata() throws {
        let original = snapshot(1, followers: ["ana"], following: ["bia"])
        let data = try JSONEncoder().encode(original)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "importedScope")
        let decoded = try JSONDecoder().decode(IGSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.scope, .both)
        XCTAssertTrue(decoded.hasBothLists)
        XCTAssertEqual(decoded.followers, original.followers)
    }

    func testParserImportsOnlySelectedList() throws {
        let folder = try temporaryFolder()
        try json(["ana", "ana", "bia"]).write(to: folder.appendingPathComponent("followers_1.json"))
        try json(["caio"]).write(to: folder.appendingPathComponent("following.json"))
        var options = IGImportOptions()
        options.scope = .followers
        let result = try IGParser.snapshot(from: folder, options: options)
        XCTAssertEqual(result.scope, .followers)
        XCTAssertEqual(result.followers.map(\.username), ["ana", "bia"])
        XCTAssertTrue(result.following.isEmpty)
    }

    func testParserDetectsPartialExportAndRejectsMissingSelection() throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("followers_1.json")
        try json(["ana"]).write(to: file)
        XCTAssertEqual(try IGParser.snapshot(fromJSONFiles: [file]).scope, .followers)
        var options = IGImportOptions()
        options.scope = .following
        XCTAssertThrowsError(try IGParser.snapshot(from: folder, options: options))
    }

    func testInvalidJSONAndMalformedRecordsCannotBecomeEmptyLists() throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("followers_1.json")
        for invalid in ["not-json", "{}", #"[{"unexpected":"value"}]"#,
                        #"[{"string_list_data":[{"value":"ana"}]},{"unexpected":"value"}]"#] {
            try Data(invalid.utf8).write(to: file)
            XCTAssertThrowsError(try IGParser.snapshot(from: folder), invalid)
        }
        try Data("[]".utf8).write(to: file)
        XCTAssertTrue(try IGParser.snapshot(from: folder).followers.isEmpty)
    }

    func testPreviewGroupsLooseJSONsAndReportsFailedFiles() async throws {
        let folder = try temporaryFolder()
        let followers = folder.appendingPathComponent("followers_1.json")
        let following = folder.appendingPathComponent("following.json")
        try json(["ana"]).write(to: followers)
        try json(["bia"]).write(to: following)
        let missing = folder.appendingPathComponent("missing.zip")
        let preview = await InstagramStore.prepareItems([followers, following, missing], options: .init())
        XCTAssertEqual(preview.snapshots.count, 1)
        XCTAssertEqual(preview.followers, 1)
        XCTAssertEqual(preview.following, 1)
        XCTAssertEqual(preview.errors.count, 1)
    }

    @MainActor
    func testDuplicatesCanBeSkippedOrAllowedAndPersistWithScope() throws {
        let folder = try temporaryFolder()
        let store = InstagramStore(dataFolder: folder)
        let first = snapshot(1, followers: ["ana"], scope: .followers)
        XCTAssertEqual(store.add(first), 1)
        XCTAssertEqual(store.add(snapshot(1, followers: ["ana"], scope: .followers)), 0)
        XCTAssertEqual(store.add(snapshot(1, followers: ["ana"], scope: .followers), skipDuplicates: false), 1)
        let reloaded = InstagramStore(dataFolder: folder)
        XCTAssertEqual(reloaded.snapshots.count, 2)
        XCTAssertTrue(reloaded.snapshots.allSatisfy { $0.scope == .followers })
        XCTAssertNil(reloaded.latest?.followingDate)
    }

    @MainActor
    func testSaveFailureDoesNotReportSuccessOrKeepUnsavedSnapshot() throws {
        let folder = try temporaryFolder()
        let store = InstagramStore(dataFolder: folder)
        try FileManager.default.removeItem(at: folder)
        XCTAssertEqual(store.add(snapshot(1, followers: ["ana"])), 0)
        XCTAssertTrue(store.snapshots.isEmpty)
        XCTAssertNil(store.lastMessage)
        XCTAssertFalse(store.lastErrors.isEmpty)
    }

    func testCustomNameAndDateApplyWithoutChangingCollectedScope() {
        let original = snapshot(1, followers: ["ana"], scope: .followers)
        var options = IGImportOptions()
        options.name = "  Novembro  "
        options.customDate = Date(timeIntervalSince1970: 5 * 86_400)
        let result = options.applying(to: original)
        XCTAssertEqual(result.sourceName, "Novembro")
        XCTAssertEqual(result.date, options.customDate)
        XCTAssertEqual(result.scope, .followers)
        XCTAssertEqual(result.id, original.id)
    }
}
