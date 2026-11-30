import XCTest
@testable import ArteusTools

final class InstagramProfilePageTests: XCTestCase {
    func testEnglishMeta() {
        let p = IGProfilePage.parse(
            username: "ana.s",
            ogTitle: "Ana Silva (@ana.s) • Instagram photos and videos",
            ogDesc: "1,234 Followers, 567 Following, 89 Posts - See Instagram photos and videos from Ana Silva (@ana.s)",
            ogImage: "https://scontent.cdninstagram.com/v/abc.jpg?x=1",
            desc: "1,234 Followers, 567 Following, 89 Posts - Ana Silva (@ana.s) on Instagram: \"Floripa 🌊\"")!
        XCTAssertEqual(p.fullName, "Ana Silva")
        XCTAssertEqual(p.followerCount, 1234)
        XCTAssertEqual(p.followingCount, 567)
        XCTAssertEqual(p.postCount, 89)
        XCTAssertEqual(p.biography, "Floripa 🌊")
        XCTAssertNotNil(p.picURL)
    }

    func testPortugueseCompactMeta() {
        let p = IGProfilePage.parse(
            username: "loja",
            ogTitle: "Loja (@loja) • Fotos e vídeos do Instagram",
            ogDesc: "1,2 mil seguidores, 300 seguindo, 1.050 publicações - Veja as fotos e vídeos do Instagram de Loja (@loja)",
            ogImage: "", desc: "")!
        XCTAssertEqual(p.followerCount, 1200)
        XCTAssertEqual(p.followingCount, 300)
        XCTAssertEqual(p.postCount, 1050)
    }

    func testSuffixK() {
        XCTAssertEqual(IGProfilePage.number(before: ["followers"], in: "12.5K Followers, 3 Following"), 12500)
        XCTAssertEqual(IGProfilePage.number(before: ["followers"], in: "2M Followers"), 2_000_000)
    }

    func testLoginPageIsNotAProfile() {
        XCTAssertNil(IGProfilePage.parse(username: "ana", ogTitle: "Instagram", ogDesc: "Create an account or log in", ogImage: "", desc: ""))
    }
}

final class InstagramAnonymousTests: XCTestCase {
    func testEntityDecoding() {
        XCTAssertEqual(IGAnonymousProfile.decodeEntities("NASA (&#064;nasa) &#x2022; Instagram"), "NASA (@nasa) • Instagram")
        XCTAssertEqual(IGAnonymousProfile.decodeEntities("Tom &amp; Jerry &quot;oi&quot;"), "Tom & Jerry \"oi\"")
    }

    func testDecodedPreviewParses() {
        let t = IGAnonymousProfile.decodeEntities("NASA (&#064;nasa) &#x2022; Instagram photos and videos")
        let d = IGAnonymousProfile.decodeEntities("104M Followers, 95 Following, 5,032 Posts - See Instagram photos and videos from NASA (&#064;nasa)")
        let p = IGProfilePage.parse(username: "nasa", ogTitle: t, ogDesc: d, ogImage: "", desc: "")!
        XCTAssertEqual(p.fullName, "NASA")
        XCTAssertEqual(p.followerCount, 104_000_000)
        XCTAssertEqual(p.followingCount, 95)
        XCTAssertEqual(p.postCount, 5032)
    }
}
