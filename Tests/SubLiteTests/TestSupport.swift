import AppKit
import XCTest

enum TestSupport {
    private static let appBootstrap: Void = {
        _ = NSApplication.shared
    }()

    static func ensureAppInitialized() {
        _ = appBootstrap
    }

    static func makeTemporaryDirectory(prefix: String = "SubLiteTests") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.standardizedFileURL
    }

    static func makeIsolatedUserDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.local.sublite.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    static func destroyIsolatedUserDefaults(suiteName: String) {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }
}

final class StandardDefaultsGuard {
    private var snapshot: [String: Any?] = [:]

    init(keys: [String]) {
        for key in keys {
            snapshot[key] = UserDefaults.standard.object(forKey: key)
        }
    }

    func restore() {
        for (key, value) in snapshot {
            if let value = value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}
