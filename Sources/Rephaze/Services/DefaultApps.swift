import AppKit
import CoreServices
import Darwin
import UniformTypeIdentifiers

/// Thin wrapper over the public NSWorkspace / LaunchServices APIs (macOS 12+).
///
/// Since macOS 26.4, every app-made change to a default app shows a macOS
/// confirmation ("Use" / "Keep"), one per file type. The set calls below return
/// once the user has answered.
enum DefaultApps {
    enum Failure: LocalizedError {
        case unknownType(String)

        var errorDescription: String? {
            switch self {
            case .unknownType(let id): return "macOS doesn't recognize the file type \(id)."
            }
        }
    }

    // MARK: File types and link types

    /// The app that currently opens this type or scheme.
    static func currentHandler(for target: HandlerTarget) -> URL? {
        switch target {
        case .contentType(let id):
            guard let type = UTType(id) else { return nil }
            return NSWorkspace.shared.urlForApplication(toOpen: type)
        case .urlScheme(let scheme):
            guard let sample = sampleURL(for: scheme) else { return nil }
            return NSWorkspace.shared.urlForApplication(toOpen: sample)
        }
    }

    /// Every registered app that declares it can open this type or scheme.
    static func candidates(for target: HandlerTarget) -> [URL] {
        switch target {
        case .contentType(let id):
            guard let type = UTType(id) else { return [] }
            return NSWorkspace.shared.urlsForApplications(toOpen: type)
        case .urlScheme(let scheme):
            guard let sample = sampleURL(for: scheme) else { return [] }
            return NSWorkspace.shared.urlsForApplications(toOpen: sample)
        }
    }

    /// Make `appURL` the default. macOS asks the user to confirm.
    static func setHandler(_ appURL: URL, for target: HandlerTarget) async throws {
        switch target {
        case .contentType(let id):
            guard let type = UTType(id) else { throw Failure.unknownType(id) }
            try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpen: type)
        case .urlScheme(let scheme):
            try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: scheme)
        }
    }

    /// Errors that mean the request never reached the user (an unknown type, a missing app).
    /// Anything else that leaves the default unchanged is the user choosing "Keep":
    /// macOS reports a declined confirmation as an ordinary error, not as a cancel.
    static func isPrePromptFailure(_ error: Error) -> Bool {
        if error is Failure { return true }
        let ns = error as NSError
        return ns.domain == NSCocoaErrorDomain
            && (ns.code == NSFileNoSuchFileError || ns.code == NSFileReadNoSuchFileError)
    }

    /// Ask LaunchServices to (re)read an app bundle, so its declared types show up.
    static func register(_ appURL: URL) {
        _ = LSRegisterURL(appURL as CFURL, false)
    }

    private static func sampleURL(for scheme: String) -> URL? {
        scheme == "mailto" ? URL(string: "mailto:someone@example.com") : URL(string: "\(scheme)://example.com")
    }

    // MARK: Single files

    /// The app that would open this particular file, including any per-file override.
    static func appForFile(_ fileURL: URL) -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: fileURL)
    }

    /// The default app for this file's type, ignoring any per-file override.
    static func defaultAppForType(of fileURL: URL) -> URL? {
        guard let type = (try? fileURL.resourceValues(forKeys: [.contentTypeKey]))?.contentType else { return nil }
        return NSWorkspace.shared.urlForApplication(toOpen: type)
    }

    /// Give one file its own app (Finder's Get Info → Open with, without Change All).
    static func setHandler(_ appURL: URL, forFile fileURL: URL) async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenFileAt: fileURL)
    }

    /// Where macOS records a single file's own app.
    static let openWithAttribute = "com.apple.LaunchServices.OpenWith"

    /// True when the file has its own-app record. Only "no such attribute" and "not supported
    /// on this drive" count as no record: any other error (no permission, a read error) is
    /// treated as "maybe", so a reset is never reported as done when it can't be confirmed.
    static func hasOpenWithAttribute(_ fileURL: URL) -> Bool {
        fileURL.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            if getxattr(path, openWithAttribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0 { return true }
            return !(errno == ENOATTR || errno == ENOTSUP)
        }
    }

    /// Removes the file's own-app record. Only this attribute is touched.
    static func removeOpenWithAttribute(_ fileURL: URL) -> Bool {
        fileURL.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return removexattr(path, openWithAttribute, XATTR_NOFOLLOW) == 0
        }
    }

    static func samePath(_ a: URL?, _ b: URL?) -> Bool {
        a?.standardizedFileURL.path == b?.standardizedFileURL.path
    }
}
