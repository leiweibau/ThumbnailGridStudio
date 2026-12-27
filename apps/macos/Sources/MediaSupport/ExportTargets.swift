import Foundation

/// Reserve all names for a job together, before starting parallel file operations.
public struct ExportTargets {
    private var reserved = Set<String>()

    public init() {}

    public mutating func reserve(sheet: String, folder: String? = nil) -> Bool {
        let keys = [sheet, folder].compactMap { $0?.precomposedStringWithCanonicalMapping.lowercased() }
        guard reserved.isDisjoint(with: keys) else { return false }
        reserved.formUnion(keys)
        return true
    }
}
