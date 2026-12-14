import Foundation

public struct Localization: Sendable {
    public static let app = Localization(preferredLanguages: resources.preferredLocalizations + Locale.preferredLanguages)
    public static let commandLine = Localization(preferredLanguages: commandLineLanguages())

    static let resources: Bundle = {
        if Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en") != nil {
            return .main
        }
        // A bundled CLI can be invoked directly, outside the app's launch context.
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
            if contents.lastPathComponent == "Contents",
               let appBundle = Bundle(url: contents.deletingLastPathComponent()),
               appBundle.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "en") != nil {
                return appBundle
            }
        }
        return .module
    }()

    public static var availableLanguages: [String] { resources.localizations }

    public let language: String
    private let bundle: Bundle
    private let fallback: Bundle

    public init(preferredLanguages: [String]) {
        let resources = Self.resources
        let fallback = Self.languageBundle("en", in: resources) ?? resources
        let language = Bundle.preferredLocalizations(
            from: resources.localizations,
            forPreferences: preferredLanguages + ["en"]
        ).first ?? "en"

        self.language = language
        self.fallback = fallback
        self.bundle = Self.languageBundle(language, in: resources) ?? fallback
    }

    public var isRightToLeft: Bool {
        Locale.Language(identifier: language).characterDirection == .rightToLeft
    }

    public func text(_ key: String) -> String {
        let value = bundle.localizedString(forKey: key, value: nil, table: nil)
        return value == key ? fallback.localizedString(forKey: key, value: nil, table: nil) : value
    }

    public func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
    }

    public func label(_ label: String, value: String) -> String {
        format("common.label_value", label, value)
    }

    public func fileSize(_ byteCount: Int64) -> String {
        byteCount.formatted(.byteCount(style: .file).locale(Locale(identifier: language)))
    }

    public func bitrate(_ bitsPerSecond: Int64) -> String {
        guard bitsPerSecond > 0 else { return text("metadata.unknown_value") }
        let kilobits = Double(bitsPerSecond) / 1000
        return kilobits >= 1000
            ? format("metadata.megabits", kilobits / 1000)
            : format("metadata.kilobits", kilobits)
    }

    private static func languageBundle(_ language: String, in resources: Bundle) -> Bundle? {
        resources.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:))
    }

    private static func commandLineLanguages() -> [String] {
        let environment = ProcessInfo.processInfo.environment
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"]
            .compactMap { environment[$0] }
            .first { !$0.isEmpty }
        guard let locale,
              let identifier = locale.split(whereSeparator: { $0 == "." || $0 == "@" }).first else {
            return Locale.preferredLanguages
        }
        if identifier == "C" || identifier == "POSIX" { return ["en"] }
        return [Locale.canonicalLanguageIdentifier(from: String(identifier))]
    }
}
