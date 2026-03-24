import Foundation

struct AppPreferencesClient {
    let loadMaxDimension: @Sendable () -> Int?
    let saveMaxDimension: @Sendable (Int) -> Void

    static let defaultMaxDimension = 2400

    static let live = AppPreferencesClient(
        loadMaxDimension: {
            let value = UserDefaults.standard.integer(forKey: UserDefaultsKeys.maxDimension)
            return value > 0 ? value : nil
        },
        saveMaxDimension: { value in
            UserDefaults.standard.set(value, forKey: UserDefaultsKeys.maxDimension)
        }
    )
}

private enum UserDefaultsKeys {
    static let maxDimension = "ImageResizer.maxDimension"
}
