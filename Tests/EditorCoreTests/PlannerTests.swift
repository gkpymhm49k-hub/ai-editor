import EditorCore
import Foundation
import XCTest

final class PlannerTests: XCTestCase {
    private func scene(_ filename: String, at start: Double = 0, duration: Double = 7,
                       score: Double = 80, fingerprint: UInt64 = .max) -> Candidate {
        Candidate(url: URL(fileURLWithPath: "/" + filename), start: start, duration: duration,
                  score: score, fingerprint: fingerprint, labels: [])
    }

    func testSelectsByScoreThenOrdersSourcesAndTrimsToTarget() {
        let cuts = Planner.makeCuts(from: [scene("C", score: 10), scene("B", score: 99),
                                           scene("A", score: 88, fingerprint: 0)],
                                    seconds: 6, style: .cinematic)
        XCTAssertEqual(cuts.map { $0.url.lastPathComponent }, ["A", "B"])
        XCTAssertEqual(cuts.map(\.duration).reduce(0, +), 6, accuracy: 0.0001)
        XCTAssertEqual(cuts.first?.start, 2.75)
    }

    func testPrefersVisualVariety() {
        let cuts = Planner.makeCuts(from: [scene("A", score: 99), scene("B", score: 98),
                                           scene("C", score: 60, fingerprint: 0)],
                                    seconds: 4, style: .reels)
        XCTAssertEqual(cuts.map { $0.url.lastPathComponent }, ["A", "C"])
    }

    func testNeverUsesRejectedOrOverlappingScenes() {
        let rejected = scene("B", score: 100)
        let cuts = Planner.makeCuts(from: [scene("A", score: 99), scene("A", at: 2), rejected],
                                    seconds: 60, style: .relaxing, rejected: [rejected])
        XCTAssertEqual(cuts.count, 1)
        XCTAssertEqual(cuts.first?.duration, 7)
    }

    func testExtendsShotsWhenNeededToReachTarget() {
        let cuts = Planner.makeCuts(from: [scene("A", duration: 5)], seconds: 5, style: .reels)
        XCTAssertEqual(cuts.first?.start, 0)
        XCTAssertEqual(cuts.first?.duration, 5)
    }

    func testSupportsCustomPace() {
        let cuts = Planner.makeCuts(from: [scene("A", fingerprint: 0), scene("B")], seconds: 6,
                                    style: .custom, customShotSeconds: 3)
        XCTAssertEqual(cuts.map(\.duration), [3, 3])
    }

    func testInvalidDataAndImpossibleDuration() {
        XCTAssertTrue(Planner.makeCuts(from: [scene("A", duration: .infinity)],
                                       seconds: 60, style: .cinematic).isEmpty)
        XCTAssertTrue(Planner.makeCuts(from: [scene("A")], seconds: .nan, style: .cinematic).isEmpty)
    }
}
