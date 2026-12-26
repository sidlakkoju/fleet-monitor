import Foundation

struct AppMover: Sendable {
    var app: URL
    var id: String
    var running: Set<String>
    var folders = [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
    var discard: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    @concurrent
    func move() async throws -> URL {
        let files = FileManager.default
        guard let folder = folders.first(where: { folder in
            files.isWritableFile(atPath: folder.path)
                || (!files.fileExists(atPath: folder.path) && (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil)
        }) else {
            throw SetupProblem(text: "Fleety may not write to the Applications folder. Drag it there in Finder.")
        }
        let target = folder.appending(path: app.lastPathComponent)
        let exists = files.fileExists(atPath: target.path)
        if exists {
            guard Bundle(url: target)?.bundleIdentifier == id else {
                throw SetupProblem(text: "Another app with this name is in the Applications folder.")
            }
            guard !running.contains(target.resolvingSymlinksInPath().path) else {
                throw SetupProblem(text: "Another Fleety is open. Quit it, then try again.")
            }
        }
        let copy = folder.appending(path: ".\(UUID().uuidString).app")
        defer { try? files.removeItem(at: copy) }
        try files.copyItem(at: app, to: copy)
        Self.clearQuarantine(copy)
        if exists { try discard(target) }
        try files.moveItem(at: copy, to: target)
        if !app.path.hasPrefix("/Volumes/"), !app.path.contains("/AppTranslocation/") {
            try? discard(app)
        }
        return target
    }

    private static func clearQuarantine(_ app: URL) {
        let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for item in [app] + inside { removexattr(item.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }
}
