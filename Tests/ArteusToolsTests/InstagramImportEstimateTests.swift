import XCTest
@testable import ArteusTools

final class InstagramImportEstimateTests: XCTestCase {
    func testUnknownOrNegativeSelectedCountsHaveNoEstimate() {
        let options = IGImportOptions()
        XCTAssertNil(IGImportEstimate(options: options, followers: nil, following: 100))
        XCTAssertNil(IGImportEstimate(options: options, followers: 100, following: nil))
        XCTAssertNil(IGImportEstimate(options: options, followers: -1, following: 100))
    }

    func testOnlySelectedListsAffectEstimate() throws {
        var options = IGImportOptions()
        options.scope = .followers
        let followers = try XCTUnwrap(IGImportEstimate(options: options, followers: 24, following: nil))
        let ignoredFollowing = try XCTUnwrap(IGImportEstimate(options: options, followers: 24, following: 1_000_000))
        XCTAssertEqual(followers.requests, 2)
        XCTAssertEqual(followers.duration, ignoredFollowing.duration)
        options.scope = .following
        XCTAssertEqual(IGImportEstimate(options: options, followers: nil, following: 24)?.duration, followers.duration)
    }

    func testPaginationRoundsEachListIndependentlyAndIncludesListPause() throws {
        let options = IGImportOptions()
        let estimate = try XCTUnwrap(IGImportEstimate(options: options, followers: 13, following: 11))
        XCTAssertEqual(estimate.requests, 3)
        // Abrir página + warmup + 3 respostas + 2 intervalos + pausa entre listas.
        XCTAssertEqual(estimate.duration.lowerBound, 2 + 4 + 3 + 10 + 15)
        XCTAssertEqual(estimate.duration.upperBound, 8 + 8 + 9 + 20 + 25)
    }

    func testEmptyListsStillNeedOneRequestEach() throws {
        let estimate = try XCTUnwrap(IGImportEstimate(options: .init(), followers: 0, following: 0))
        XCTAssertEqual(estimate.requests, 2)
        XCTAssertTrue(estimate.recommendsAPI)
    }

    func testPacePageSizeAndLongPauseSettingsChangeEstimate() throws {
        var options = IGImportOptions()
        options.scope = .followers
        let standard = try XCTUnwrap(IGImportEstimate(options: options, followers: 1_200, following: nil))
        options.pace = .relaxed
        let relaxed = try XCTUnwrap(IGImportEstimate(options: options, followers: 1_200, following: nil))
        XCTAssertGreaterThan(relaxed.duration.lowerBound, standard.duration.lowerBound)
        options.pace = .standard
        options.longPauseEvery = 5
        let morePauses = try XCTUnwrap(IGImportEstimate(options: options, followers: 1_200, following: nil))
        XCTAssertGreaterThan(morePauses.duration.upperBound, standard.duration.upperBound)
        options.pageSize = 48
        let largerPages = try XCTUnwrap(IGImportEstimate(options: options, followers: 1_200, following: nil))
        XCTAssertEqual(largerPages.requests, 25)
        XCTAssertLessThan(largerPages.duration.upperBound, standard.duration.upperBound)
    }

    func testRecommendationUsesUpperBoundAndStrictThirtyMinuteThreshold() throws {
        var options = IGImportOptions()
        options.scope = .followers
        let below = try XCTUnwrap(IGImportEstimate(options: options, followers: 1_488, following: nil))
        XCTAssertEqual(below.duration.upperBound, 1_798)
        XCTAssertTrue(below.recommendsAPI)
        XCTAssertEqual(below.label, "Até 29 min 58 s")
        options.longPauseEvery = 9
        let exactly = try XCTUnwrap(IGImportEstimate(options: options, followers: 1_476, following: nil))
        XCTAssertEqual(exactly.duration.upperBound, 1_800)
        XCTAssertFalse(exactly.recommendsAPI)
        let above = try XCTUnwrap(IGImportEstimate(options: options, followers: 1_500, following: nil))
        XCTAssertLessThan(above.duration.lowerBound, 1_800)
        XCTAssertGreaterThan(above.duration.upperBound, 1_800)
        XCTAssertFalse(above.recommendsAPI)
    }

    func testRemainingEstimateHandlesElapsedTimeAndOverruns() throws {
        var options = IGImportOptions()
        options.scope = .followers
        let estimate = try XCTUnwrap(IGImportEstimate(options: options, followers: 120, following: nil))
        XCTAssertEqual(estimate.remaining(after: 0), estimate.label)
        XCTAssertEqual(estimate.remaining(after: estimate.duration.upperBound - 1), "Menos de 1 min")
        XCTAssertEqual(estimate.remaining(after: estimate.duration.upperBound), "Levando mais tempo que o previsto")
        XCTAssertEqual(estimate.remaining(after: estimate.duration.upperBound + 100), "Levando mais tempo que o previsto")
    }

    func testInvalidPageSizeUsesSameFallbackAsDownloader() throws {
        var options = IGImportOptions()
        options.scope = .followers
        options.pageSize = 0
        let estimate = try XCTUnwrap(IGImportEstimate(options: options, followers: 24, following: nil))
        XCTAssertEqual(estimate.requests, 2)
        XCTAssertEqual(options.effectivePageSize, 12)
    }
}
