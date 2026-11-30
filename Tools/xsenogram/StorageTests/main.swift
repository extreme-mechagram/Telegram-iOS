import Foundation

let root = FileManager.default.temporaryDirectory.appendingPathComponent("xs-storage-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let shared = root.appendingPathComponent("shared")
try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
let support = root.appendingPathComponent("support")
let first = try xsenogramStorageContainer(appGroupURL: nil, applicationSupportURL: support)
assert(first.path == support.appendingPathComponent("XsenogramData").path)
let accountFile = first.appendingPathComponent("account-fixture")
try Data("keep account data".utf8).write(to: accountFile)
let reopened = try xsenogramStorageContainer(appGroupURL: nil, applicationSupportURL: support)
assert(reopened == first)
let resigned = try xsenogramStorageContainer(appGroupURL: shared, applicationSupportURL: support)
assert(resigned == first)
let saved = try String(contentsOf: accountFile, encoding: .utf8)
assert(saved == "keep account data")
let entitledSupport = root.appendingPathComponent("entitled-support")
let entitled = try xsenogramStorageContainer(appGroupURL: shared, applicationSupportURL: entitledSupport)
assert(entitled == shared)
assert(!FileManager.default.fileExists(atPath: entitledSupport.path))
let blocked = root.appendingPathComponent("blocked")
try Data().write(to: blocked)
do {
    _ = try xsenogramStorageContainer(appGroupURL: nil, applicationSupportURL: blocked)
    fatalError("Storage failure was ignored")
} catch {}
print("PASS: group access, first sideload, persistent data, re-sign and storage failure")
