import Foundation

/// The app and its notification extension share this. Its name comes from the build, so a build under another name has its own.
let sharedContainer = (Bundle.main.object(forInfoDictionaryKey: "HilltopAppGroup") as? String).flatMap {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
}
