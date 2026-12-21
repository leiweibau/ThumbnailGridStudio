import XCTest
@testable import ThumbnailGridStudio

final class ManualGridTests: XCTestCase {
    func testDimensionLimits() {
        var grid = ManualGrid(columns: .min, rows: .max)
        XCTAssertEqual(grid.columns, 1)
        XCTAssertEqual(grid.rows, 10)
        XCTAssertEqual(grid.timestamps.count, 10)
        let original = grid
        for (columns, rows) in [(0, 1), (1, 0), (11, 1), (1, 11)] {
            XCTAssertFalse(grid.canResize(columns: columns, rows: rows))
            grid.resize(columns: columns, rows: rows)
            XCTAssertEqual(grid, original)
        }
        grid.resize(columns: 10, rows: 10)
        XCTAssertEqual(grid.timestamps.count, 100)
    }

    func testCaptureReplaceAndClearKeepPositionsAndDuplicates() {
        var grid = ManualGrid(columns: 2, rows: 2)
        XCTAssertEqual(grid.nextFree(after: -1), 0)
        grid.capture(at: 0, time: 9)
        grid.capture(at: 2, time: 9)
        grid.capture(at: 3, time: 0)
        XCTAssertEqual(grid.nextFree(after: 3), 1)
        grid.capture(at: 1, time: 4)
        XCTAssertTrue(grid.isComplete)
        XCTAssertNil(grid.nextFree(after: 1))
        grid.capture(at: 1, time: 2)
        XCTAssertEqual(grid.timestamps, [9, 2, 9, 0])
        grid.clear(at: 1)
        XCTAssertFalse(grid.isComplete)
        XCTAssertEqual(grid.timestamps, [9, nil, 9, 0])
        XCTAssertEqual(grid.nextFree(after: 1), 1)
        grid.clear(at: 3)
        XCTAssertEqual(grid.nextFree(after: 1), 3)
    }

    func testInvalidCapturesAndIndicesDoNotChangeGrid() {
        var grid = ManualGrid(columns: 1, rows: 1)
        grid.capture(at: 0, time: 3)
        for time in [-1, Double.nan, .infinity] {
            grid.capture(at: 0, time: time)
        }
        for index in [-1, 1, Int.max] {
            grid.capture(at: index, time: 5)
            grid.clear(at: index)
            XCTAssertNil(grid.nextFree(after: index))
        }
        XCTAssertEqual(grid.timestamps, [3])
    }

    func testShrinkChecksPositionsNotJustNumberOfCaptures() {
        var grid = ManualGrid(columns: 4, rows: 4)
        grid.capture(at: 12, time: 0)
        let original = grid
        XCTAssertFalse(grid.canResize(columns: 4, rows: 3))
        grid.resize(columns: 4, rows: 3)
        XCTAssertEqual(grid, original)
        grid.clear(at: 12)
        for index in 0..<12 {
            grid.capture(at: index, time: Double(index))
        }
        XCTAssertTrue(grid.canResize(columns: 4, rows: 3))
        grid.resize(columns: 4, rows: 3)
        XCTAssertTrue(grid.isComplete)
        XCTAssertFalse(grid.canResize(columns: 3, rows: 3))
        grid.resize(columns: 5, rows: 3)
        XCTAssertFalse(grid.isComplete)
        XCTAssertEqual(grid.timestamps.count, 15)
        XCTAssertEqual(grid.timestamps[11], 11)
        XCTAssertEqual(grid.nextFree(after: -1), 12)
    }

    func testEmptyAutofillUsesAutomaticRange() {
        var grid = ManualGrid(columns: 3, rows: 1)
        grid.autofill(duration: 100)
        XCTAssertEqual(grid.timestamps, [5, 50, 95])
        var single = ManualGrid(columns: 1, rows: 1)
        single.autofill(duration: 9)
        XCTAssertEqual(single.timestamps, [4.5])
    }

    func testAutofillUsesMaximumNotLastAndLeavesCapturesIntact() {
        var grid = ManualGrid(columns: 3, rows: 2)
        grid.capture(at: 1, time: 12)
        grid.capture(at: 2, time: 12)
        grid.capture(at: 4, time: 3)
        grid.autofill(duration: 20)
        XCTAssertEqual(grid.timestamps, [14, 12, 12, 16, 3, 18])
        let complete = grid
        grid.autofill(duration: 100)
        XCTAssertEqual(grid, complete)
        grid.clear(at: 0)
        grid.autofill(duration: 20)
        XCTAssertEqual(grid.timestamps[0], 19)
    }

    func testAutofillWithoutUsableIntervalDoesNothing() {
        var grid = ManualGrid(columns: 2, rows: 1)
        grid.capture(at: 1, time: 10)
        let original = grid
        for duration in [-1, 0, 9, 10, Double(10).nextUp, .infinity, .nan] {
            grid.autofill(duration: duration)
            XCTAssertEqual(grid, original)
        }
    }
}
