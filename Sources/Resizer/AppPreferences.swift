import Foundation

enum ResizeOutputPolicy: String, Sendable {
    case replaceOriginal

    var description: String {
        switch self {
        case .replaceOriginal:
            return "Original files are resized in place."
        }
    }
}

struct AppPreferencesClient {
    let loadMaxDimension: @Sendable () -> Int?
    let saveMaxDimension: @Sendable (Int) -> Void
    let outputPolicy: ResizeOutputPolicy

    static let defaultMaxDimension = 2400

    static let live = AppPreferencesClient(
        loadMaxDimension: {
            let value = UserDefaults.standard.integer(forKey: UserDefaultsKeys.maxDimension)
            return value > 0 ? value : nil
        },
        saveMaxDimension: { value in
            UserDefaults.standard.set(value, forKey: UserDefaultsKeys.maxDimension)
        },
        outputPolicy: .replaceOriginal
    )
}

private enum UserDefaultsKeys {
    static let maxDimension = "ImageResizer.maxDimension"
}
