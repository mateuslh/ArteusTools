import XCTest
@testable import ArteusTools

final class InstagramProfileTests: XCTestCase {
    func testWebProfileParsing() {
        let user: [String: Any] = [
            "id": "123", "username": "ana", "full_name": "Ana Silva", "is_private": true, "is_verified": false,
            "profile_pic_url": "https://scontent.cdninstagram.com/v/t51/abc.jpg?sig=1", "biography": "oi",
            "edge_followed_by": ["count": 1500], "edge_follow": ["count": 300], "edge_owner_to_timeline_media": ["count": 42],
        ]
        let p = IGProfile.fromWebProfile(user, checked: Date())!
        XCTAssertEqual(p.pk, "123")
        XCTAssertEqual(p.displayName, "Ana Silva")
        XCTAssertEqual(p.followerCount, 1500)
        XCTAssertEqual(p.followingCount, 300)
        XCTAssertEqual(p.postCount, 42)
        XCTAssertEqual(p.isPrivate, true)
        XCTAssertEqual(p.picKey, "/v/t51/abc.jpg", "a chave da foto ignora a assinatura da URL")
    }

    func testListDataDoesNotEraseDetails() {
        let old = Date(timeIntervalSince1970: 0), now = Date()
        var detailed = IGProfile(username: "ana", fullName: "Ana", biography: "bio", followerCount: 10, checkedAt: old, firstSeen: old, lastSeen: old)
        detailed.cachedPicID = "x"
        let fromList = IGProfile(username: "ana", pk: "1", fullName: "Ana S", picURL: "https://a/b.jpg", firstSeen: now, lastSeen: now)
        let m = detailed.merged(with: fromList)
        XCTAssertEqual(m.fullName, "Ana S")
        XCTAssertEqual(m.biography, "bio")
        XCTAssertEqual(m.followerCount, 10)
        XCTAssertEqual(m.cachedPicID, "x")
        XCTAssertEqual(m.firstSeen, old)
        XCTAssertEqual(m.lastSeen, now)
    }
}
