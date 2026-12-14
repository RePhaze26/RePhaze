import Foundation
import UniformTypeIdentifiers

/// How clearly an app says it can open a file type or link.
enum Support: Int, Comparable {
    /// The app doesn't mention the type at all.
    case none = 0
    /// Only covered by a broad category such as "any movie" or "any file", which doesn't mean
    /// the app can read this format (QuickTime Player and WebM video, for example).
    case general
    /// The app lists the type, its extension, or a specific family it belongs to.
    case listed

    static func < (a: Support, b: Support) -> Bool { a.rawValue < b.rawValue }
}

/// Reads which types an app says it opens, from its own Info.plist. Read-only, and nothing
/// from the file is shown to the user. Results are cached per app copy until the next scan.
enum DocumentSupport {
    private struct Declared {
        var types: Set<String> = []
        var extensions: Set<String> = []
        var schemes: Set<String> = []
        /// "*" in the extension list: the app accepts any file.
        var anyFile = false
    }

    /// Categories that say "any file of this kind" rather than a format the app can read.
    /// Images aren't here: apps that list "any image" use macOS's own image support, which
    /// reads every common format.
    private static let broad: Set<String> = [
        "public.item", "public.data", "public.content", "public.composite-content",
        "public.movie", "public.video", "public.audiovisual-content", "public.audio",
    ]

    /// Real Info.plist files are a few kilobytes; anything far larger is ignored.
    private static let maxPlistBytes = 4 * 1_048_576

    private static let lock = NSLock()
    private static var cache: [String: Declared] = [:]
    /// Answers already worked out: app menus ask the same questions on every redraw.
    private static var answers: [String: Support] = [:]

    static func clearCache() {
        lock.lock()
        cache.removeAll()
        answers.removeAll()
        lock.unlock()
    }

    /// `listedByMacOS`: macOS offers this app for the type (it may do so through a broad category).
    static func support(of appURL: URL, for target: HandlerTarget, listedByMacOS: Bool) -> Support {
        let key = "\(appURL.standardizedFileURL.path)|\(target.key)|\(listedByMacOS)"
        lock.lock()
        if let known = answers[key] { lock.unlock(); return known }
        lock.unlock()
        let answer = work(appURL, target, listedByMacOS)
        lock.lock()
        answers[key] = answer
        lock.unlock()
        return answer
    }

    private static func work(_ appURL: URL, _ target: HandlerTarget, _ listedByMacOS: Bool) -> Support {
        let declared = declaredTypes(of: appURL)
        switch target {
        case .urlScheme(let scheme):
            if declared.schemes.contains(scheme.lowercased()) || listedByMacOS { return .listed }
            return .none

        case .contentType(let id):
            if declared.types.contains(id) { return .listed }
            guard let type = UTType(id) else { return listedByMacOS ? .general : .none }
            let extensions = Set((type.tags[.filenameExtension] ?? []).map { $0.lowercased() })
            if !extensions.isDisjoint(with: declared.extensions) { return .listed }

            var coveredBroadly = declared.anyFile
            for declaredID in declared.types {
                guard let parent = UTType(declaredID), type.conforms(to: parent) else { continue }
                if broad.contains(declaredID) {
                    coveredBroadly = true
                } else {
                    return .listed   // a specific family, e.g. "MPEG-4" or "plain text"
                }
            }
            return (coveredBroadly || listedByMacOS) ? .general : .none
        }
    }

    private static func declaredTypes(of appURL: URL) -> Declared {
        let key = appURL.standardizedFileURL.path
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()

        let declared = readDeclared(appURL)
        lock.lock()
        cache[key] = declared
        lock.unlock()
        return declared
    }

    private static func readDeclared(_ appURL: URL) -> Declared {
        var result = Declared()
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let size = (try? plistURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size <= maxPlistBytes,
              let data = try? Data(contentsOf: plistURL),
              let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return result }

        for docType in info["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
            for id in docType["LSItemContentTypes"] as? [String] ?? [] {
                result.types.insert(id)
            }
            for ext in docType["CFBundleTypeExtensions"] as? [String] ?? [] {
                let lower = ext.lowercased()
                if lower == "*" { result.anyFile = true } else { result.extensions.insert(lower) }
            }
            if (docType["CFBundleTypeOSTypes"] as? [String] ?? []).contains("****") {
                result.anyFile = true
            }
        }
        for urlType in info["CFBundleURLTypes"] as? [[String: Any]] ?? [] {
            for scheme in urlType["CFBundleURLSchemes"] as? [String] ?? [] {
                result.schemes.insert(scheme.lowercased())
            }
        }
        return result
    }
}
