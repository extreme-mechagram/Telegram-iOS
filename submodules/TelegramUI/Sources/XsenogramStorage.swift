import Foundation

// Keep sideloaded builds usable when their signing profile has no App Group.
// Once the local container has been used, retain it across re-signs/updates.
func xsenogramStorageContainer(appGroupURL: URL?, applicationSupportURL: URL) throws -> URL {
    let fallback = applicationSupportURL.appendingPathComponent("XsenogramData", isDirectory: true)
    let marker = fallback.appendingPathComponent(".xsenogram-container")
    if FileManager.default.fileExists(atPath: marker.path) {
        return fallback
    }
    if let appGroupURL = appGroupURL {
        return appGroupURL
    }
    try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
    try Data("Xsenogram storage v1\n".utf8).write(to: marker, options: .atomic)
    return fallback
}
