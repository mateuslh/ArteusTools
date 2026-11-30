import XCTest
@testable import ArteusTools

final class InstagramRenameTests: XCTestCase {
    private func snap(_ day: Int, followers: [(String, String?)], following: [(String, String?)] = []) -> IGSnapshot {
        IGSnapshot(id: UUID(), date: Date(timeIntervalSince1970: Double(day) * 86_400), importedAt: Date(),
                   sourceName: "API", followers: followers.map { IGAccount(username: $0.0, since: nil, pk: $0.1) },
                   following: following.map { IGAccount(username: $0.0, since: nil, pk: $0.1) }, importedScope: .both)
    }

    func testSamePKWithNewUsernameIsRenameNotUnfollow() {
        let a = snap(1, followers: [("ana", "1"), ("bia", "2")], following: [("ana", "1")])
        let b = snap(5, followers: [("ana.nova", "1"), ("bia", "2")], following: [("ana.nova", "1")])
        let ins = IGInsights(snapshots: [a, b])
        let c = ins.latestChange!
        XCTAssertEqual(c.renames, [IGRename(from: "ana", to: "ana.nova")])
        XCTAssertTrue(c.lostFollowers.isEmpty)
        XCTAssertTrue(c.gainedFollowers.isEmpty)
        XCTAssertTrue(c.stoppedFollowing.isEmpty)
        XCTAssertTrue(c.startedFollowing.isEmpty)
        XCTAssertEqual(ins.events(.renamed).count, 1)
        let p = ins.person("ana.nova")
        XCTAssertEqual(p.previousUsernames, ["ana"])
        XCTAssertEqual(p.followerSince?.date, a.date, "desde quando deve sobreviver à troca de @")
    }

    func testWithoutPKFallsBackToLostAndGained() {
        let a = snap(1, followers: [("ana", nil)])
        let b = snap(5, followers: [("ana.nova", nil)])
        let c = IGInsights(snapshots: [a, b]).latestChange!
        XCTAssertTrue(c.renames.isEmpty)
        XCTAssertEqual(c.lostFollowers, ["ana"])
        XCTAssertEqual(c.gainedFollowers, ["ana.nova"])
    }

    func testCSVFieldQuotesCommas() {
        XCTAssertEqual(csvField("Silva, Ana"), "\"Silva, Ana\"")
        XCTAssertEqual(csvField("Ana"), "Ana")
        XCTAssertEqual(csvField(nil), "")
    }
}
