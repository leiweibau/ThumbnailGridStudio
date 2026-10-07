import Foundation

enum AppResourceBundle {
    static let bundle: Bundle = {
        if Bundle.main.url(forResource: "prev_background_dark", withExtension: "png") != nil {
            return .main
        }
        return .module
    }()
}
