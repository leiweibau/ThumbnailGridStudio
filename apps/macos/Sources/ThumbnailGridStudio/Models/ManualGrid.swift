import Foundation

struct ManualGrid: Equatable, Sendable {
    private static let dimensions = 1...10

    private(set) var columns: Int
    private(set) var rows: Int
    private(set) var timestamps: [TimeInterval?]

    init(columns: Int, rows: Int) {
        self.columns = min(max(columns, Self.dimensions.lowerBound), Self.dimensions.upperBound)
        self.rows = min(max(rows, Self.dimensions.lowerBound), Self.dimensions.upperBound)
        timestamps = Array(repeating: nil, count: self.columns * self.rows)
    }

    var isComplete: Bool { !timestamps.contains(nil) }

    func canResize(columns: Int, rows: Int) -> Bool {
        guard Self.dimensions.contains(columns), Self.dimensions.contains(rows) else { return false }
        return timestamps.dropFirst(columns * rows).allSatisfy { $0 == nil }
    }

    mutating func resize(columns: Int, rows: Int) {
        guard canResize(columns: columns, rows: rows) else { return }
        let count = columns * rows
        if count > timestamps.count {
            timestamps.append(contentsOf: repeatElement(nil, count: count - timestamps.count))
        } else {
            timestamps.removeLast(timestamps.count - count)
        }
        self.columns = columns
        self.rows = rows
    }

    func nextFree(after index: Int) -> Int? {
        guard index == -1 || timestamps.indices.contains(index) else { return nil }
        return timestamps[(index + 1)...].firstIndex(of: nil) ?? timestamps.firstIndex(of: nil)
    }

    mutating func capture(at index: Int, time: TimeInterval) {
        guard timestamps.indices.contains(index), time.isFinite, time >= 0 else { return }
        timestamps[index] = time
    }

    mutating func clear(at index: Int) {
        guard timestamps.indices.contains(index) else { return }
        timestamps[index] = nil
    }

    mutating func autofill(duration: TimeInterval) {
        guard duration.isFinite, duration > 0 else { return }
        let free = timestamps.indices.filter { timestamps[$0] == nil }
        guard !free.isEmpty else { return }

        if let latest = timestamps.compactMap({ $0 }).max() {
            guard latest.nextUp < duration else { return }
            let step = (duration - latest) / Double(free.count + 1)
            for (offset, index) in free.enumerated() {
                let time = latest + Double(offset + 1) * step
                // Rounding near the end must not select either endpoint.
                timestamps[index] = min(max(time, latest.nextUp), duration.nextDown)
            }
        } else if free.count == 1 {
            timestamps[0] = duration / 2
        } else {
            let start = duration * 0.05
            let step = (duration * 0.95 - start) / Double(free.count - 1)
            for index in free {
                timestamps[index] = min(start + Double(index) * step, duration.nextDown)
            }
        }
    }
}
