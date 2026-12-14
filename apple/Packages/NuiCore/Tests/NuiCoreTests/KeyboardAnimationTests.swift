import XCTest
@testable import NuiCore

final class KeyboardAnimationTests: XCTestCase {
    /// UIKit's keyboard animation curve sampled off an iPhone simulator: the
    /// curve at a 0.3833 s duration, in milliseconds and fractions of the
    /// travel. The composer must replay this shape, not an ease-out of the same
    /// duration, which is more than 10 points behind it mid-transition. The
    /// sampler logged at 120 Hz with timestamp jitter of about a frame, so the
    /// comparison allows a 2% band.
    private let measuredKeyboardCurve: [(milliseconds: Double, progress: Double)] = [
        (4, 0.012),
        (19, 0.092),
        (35, 0.220),
        (50, 0.355),
        (67, 0.490),
        (84, 0.604),
        (100, 0.698),
        (117, 0.772),
        (134, 0.831),
        (150, 0.875),
        (167, 0.908),
        (184, 0.933),
        (200, 0.952),
        (217, 0.965),
        (234, 0.975),
        (250, 0.982),
        (284, 0.991),
        (334, 0.997),
        (384, 0.999),
    ]

    func testMeasuredKeyboardDurationConvertsToAQuarterSecondResponse() {
        XCTAssertEqual(
            KeyboardAnimation.springResponse(keyboardDuration: 0.3833),
            0.25,
            accuracy: 0.001
        )
    }

    func testReplayedSpringMatchesTheMeasuredKeyboardCurve() {
        let response = KeyboardAnimation.springResponse(keyboardDuration: 0.3833)
        for sample in measuredKeyboardCurve {
            let played = KeyboardAnimation.progress(
                elapsed: sample.milliseconds / 1000,
                response: response
            )
            XCTAssertEqual(
                played,
                sample.progress,
                accuracy: 0.02,
                "The spring diverges from the keyboard at \(sample.milliseconds) ms"
            )
        }
    }

    func testMissingDurationCollapsesTheSpring() {
        XCTAssertEqual(KeyboardAnimation.springResponse(keyboardDuration: 0), 0)
        XCTAssertEqual(KeyboardAnimation.progress(elapsed: 0.1, response: 0), 0)
    }

    func testProgressIsMonotonicAndRestsAtOne() {
        let response = 0.25
        var previous = 0.0
        for step in 1...40 {
            let value = KeyboardAnimation.progress(
                elapsed: Double(step) / 100,
                response: response
            )
            XCTAssertGreaterThanOrEqual(value, previous)
            XCTAssertLessThanOrEqual(value, 1)
            previous = value
        }
        XCTAssertEqual(
            KeyboardAnimation.progress(elapsed: 2, response: response),
            1,
            accuracy: 0.001
        )
    }
}
