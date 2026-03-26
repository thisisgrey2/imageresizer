import Foundation

struct AppPreferencesClient {
    let loadMaxDimension: @Sendable () -> Int?
    let saveMaxDimension: @Sendable (Int) -> Void
    let loadBundledCLIAppPath: @Sendable () -> String?
    let saveBundledCLIAppPath: @Sendable (String) -> Void

    static let defaultMaxDimension = 2400

    static let live = AppPreferencesClient(
        loadMaxDimension: {
            let value = UserDefaults.standard.integer(forKey: UserDefaultsKeys.maxDimension)
            return value > 0 ? value : nil
        },
        saveMaxDimension: { value in
            UserDefaults.standard.set(value, forKey: UserDefaultsKeys.maxDimension)
        },
        loadBundledCLIAppPath: {
            UserDefaults.standard.string(forKey: UserDefaultsKeys.bundledCLIAppPath)
        },
        saveBundledCLIAppPath: { path in
            UserDefaults.standard.set(path, forKey: UserDefaultsKeys.bundledCLIAppPath)
        }
    )
}

private enum UserDefaultsKeys {
    static let maxDimension = "ImageResizer.maxDimension"
    static let bundledCLIAppPath = "ImageResizer.bundledCLIAppPath"
}
