import Foundation
import UniformTypeIdentifiers

/// Something LaunchServices can assign a default app to: a file type or a URL scheme.
enum HandlerTarget: Hashable, Codable {
    case contentType(String)   // UTType identifier, e.g. "com.adobe.pdf"
    case urlScheme(String)     // e.g. "https", "mailto"

    var key: String {
        switch self {
        case .contentType(let id): return "type:\(id)"
        case .urlScheme(let scheme): return "scheme:\(scheme)"
        }
    }
}

/// One concrete file type (or URL scheme) shown in the UI.
struct FileTypeSpec: Identifiable, Hashable {
    let target: HandlerTarget
    let label: String          // ".docx", "https:"
    let description: String    // "Word document"
    var id: String { target.key }

    /// Prefer the system's declared identifier; fall back to whatever the extension resolves to.
    static func file(_ identifier: String, ext: String, _ description: String) -> FileTypeSpec {
        let resolved = UTType(identifier)?.identifier
            ?? UTType(filenameExtension: ext)?.identifier
            ?? identifier
        return FileTypeSpec(target: .contentType(resolved), label: ".\(ext)", description: description)
    }

    static func scheme(_ scheme: String, _ description: String) -> FileTypeSpec {
        FileTypeSpec(target: .urlScheme(scheme), label: "\(scheme):", description: description)
    }
}

/// A group of related types that usually share one default app.
struct FileCategory: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let specs: [FileTypeSpec]
    /// Bundle IDs of well-known apps to list first, if installed.
    let suggested: [String]
}

enum FileTypeCatalog {
    private static let browsers = [
        "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "com.brave.Browser",
    ]
    private static let codeEditors = [
        "com.microsoft.VSCode", "com.sublimetext.4", "com.barebones.bbedit",
        "com.apple.dt.Xcode", "com.apple.TextEdit",
    ]

    static let categories: [FileCategory] = [
        FileCategory(
            id: "pdf", name: "PDF Documents", symbol: "doc.richtext",
            specs: [.file("com.adobe.pdf", ext: "pdf", "PDF document")],
            suggested: ["com.apple.Preview", "com.adobe.Acrobat.Pro", "com.adobe.Reader"] + browsers.prefix(2)
        ),
        FileCategory(
            id: "word", name: "Word Processing", symbol: "doc.text",
            specs: [
                .file("org.openxmlformats.wordprocessingml.document", ext: "docx", "Word document"),
                .file("com.microsoft.word.doc", ext: "doc", "Word 97–2004 document"),
                .file("public.rtf", ext: "rtf", "Rich Text document"),
                .file("org.oasis-open.opendocument.text", ext: "odt", "OpenDocument text"),
            ],
            suggested: ["com.apple.iWork.Pages", "com.microsoft.Word", "com.apple.TextEdit", "org.libreoffice.script"]
        ),
        FileCategory(
            id: "sheets", name: "Spreadsheets", symbol: "tablecells",
            specs: [
                .file("org.openxmlformats.spreadsheetml.sheet", ext: "xlsx", "Excel workbook"),
                .file("com.microsoft.excel.xls", ext: "xls", "Excel 97–2004 workbook"),
                .file("public.comma-separated-values-text", ext: "csv", "Comma-separated values"),
                .file("org.oasis-open.opendocument.spreadsheet", ext: "ods", "OpenDocument spreadsheet"),
            ],
            suggested: ["com.apple.iWork.Numbers", "com.microsoft.Excel", "org.libreoffice.script"]
        ),
        FileCategory(
            id: "slides", name: "Presentations", symbol: "play.rectangle",
            specs: [
                .file("org.openxmlformats.presentationml.presentation", ext: "pptx", "PowerPoint presentation"),
                .file("com.microsoft.powerpoint.ppt", ext: "ppt", "PowerPoint 97–2004 presentation"),
                .file("org.oasis-open.opendocument.presentation", ext: "odp", "OpenDocument presentation"),
            ],
            suggested: ["com.apple.iWork.Keynote", "com.microsoft.Powerpoint", "org.libreoffice.script"]
        ),
        FileCategory(
            id: "text", name: "Plain Text & Markdown", symbol: "text.alignleft",
            specs: [
                .file("public.plain-text", ext: "txt", "Plain text"),
                .file("net.daringfireball.markdown", ext: "md", "Markdown"),
                .file("com.apple.log", ext: "log", "Log file"),
            ],
            suggested: ["com.apple.TextEdit"] + codeEditors
        ),
        FileCategory(
            id: "code", name: "Code & Config Files", symbol: "chevron.left.forwardslash.chevron.right",
            specs: [
                .file("public.json", ext: "json", "JSON"),
                .file("public.yaml", ext: "yaml", "YAML"),
                .file("public.xml", ext: "xml", "XML"),
                .file("com.netscape.javascript-source", ext: "js", "JavaScript"),
                .file("public.python-script", ext: "py", "Python script"),
                .file("public.shell-script", ext: "sh", "Shell script"),
                .file("public.swift-source", ext: "swift", "Swift source"),
                .file("public.css", ext: "css", "CSS stylesheet"),
            ],
            suggested: codeEditors
        ),
        FileCategory(
            id: "web", name: "Web Pages (Files)", symbol: "globe",
            specs: [
                .file("public.html", ext: "html", "HTML document"),
                .file("com.apple.webarchive", ext: "webarchive", "Web archive"),
            ],
            suggested: browsers
        ),
        FileCategory(
            id: "browser", name: "Web Links (Default Browser)", symbol: "link",
            specs: [
                .scheme("https", "Secure web links"),
                .scheme("http", "Web links"),
            ],
            suggested: browsers
        ),
        FileCategory(
            id: "mail", name: "Email Links", symbol: "envelope",
            specs: [.scheme("mailto", "Email address links")],
            suggested: ["com.apple.mail", "com.microsoft.Outlook"]
        ),
        FileCategory(
            id: "images", name: "Images", symbol: "photo",
            specs: [
                .file("public.jpeg", ext: "jpg", "JPEG image"),
                .file("public.png", ext: "png", "PNG image"),
                .file("public.heic", ext: "heic", "HEIC image"),
                .file("com.compuserve.gif", ext: "gif", "GIF image"),
                .file("public.tiff", ext: "tiff", "TIFF image"),
                .file("org.webmproject.webp", ext: "webp", "WebP image"),
                .file("public.svg-image", ext: "svg", "SVG image"),
            ],
            suggested: ["com.apple.Preview", "com.adobe.Photoshop", "com.pixelmatorteam.pixelmator.x"]
        ),
        FileCategory(
            id: "video", name: "Video", symbol: "film",
            specs: [
                .file("public.mpeg-4", ext: "mp4", "MPEG-4 video"),
                .file("com.apple.quicktime-movie", ext: "mov", "QuickTime movie"),
                .file("com.apple.m4v-video", ext: "m4v", "M4V video"),
                .file("org.matroska.mkv", ext: "mkv", "Matroska video"),
                .file("public.avi", ext: "avi", "AVI video"),
                .file("org.webmproject.webm", ext: "webm", "WebM video"),
            ],
            suggested: ["com.apple.QuickTimePlayerX", "org.videolan.vlc", "com.colliderli.iina"]
        ),
        FileCategory(
            id: "audio", name: "Audio", symbol: "music.note",
            specs: [
                .file("public.mp3", ext: "mp3", "MP3 audio"),
                .file("com.apple.m4a-audio", ext: "m4a", "AAC audio"),
                .file("com.microsoft.waveform-audio", ext: "wav", "WAV audio"),
                .file("org.xiph.flac", ext: "flac", "FLAC audio"),
                .file("public.aiff-audio", ext: "aiff", "AIFF audio"),
            ],
            suggested: ["com.apple.Music", "com.apple.QuickTimePlayerX", "org.videolan.vlc"]
        ),
        FileCategory(
            id: "archives", name: "Archives", symbol: "archivebox",
            specs: [
                .file("public.zip-archive", ext: "zip", "ZIP archive"),
                .file("org.gnu.gnu-zip-archive", ext: "gz", "Gzip archive"),
                .file("public.tar-archive", ext: "tar", "Tar archive"),
                .file("org.7-zip.7-zip-archive", ext: "7z", "7-Zip archive"),
                .file("com.rarlab.rar-archive", ext: "rar", "RAR archive"),
            ],
            suggested: ["com.apple.archiveutility"]
        ),
    ]
}

/// A file type the user added themselves (File Types → Add File Type…).
/// Each one becomes its own group on File Types and works like a built-in type.
struct CustomFileType: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var extensions: [String]   // lowercased, without the dot

    static let categoryPrefix = "custom-"
    static let maxExtensions = 50
    static let maxNameLength = 60

    /// Letters, numbers, - + and _, up to 32 characters, and something macOS accepts as an
    /// extension. Anything else can't name a file type and would break the File Types list.
    static func isValidExtension(_ ext: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-+_"))
        return !ext.isEmpty && ext.count <= 32
            && ext.unicodeScalars.allSatisfy { $0.isASCII && allowed.contains($0) }
            && UTType(filenameExtension: ext) != nil
    }

    /// Saved types whose extensions are all valid (a damaged or hand-edited file can't add broken rows).
    var isValid: Bool {
        !extensions.isEmpty && extensions.count <= Self.maxExtensions && extensions.allSatisfy(Self.isValidExtension)
    }

    var categoryID: String { Self.categoryPrefix + id.uuidString }

    var category: FileCategory {
        FileCategory(
            id: categoryID,
            name: name,
            symbol: "doc.badge.plus",
            specs: extensions.map { FileTypeSpec.file("", ext: $0, Self.describe($0)) },
            suggested: []
        )
    }

    /// macOS's own description of an extension, e.g. "Log File", or ".xyz file" if it has none.
    static func describe(_ ext: String) -> String {
        guard let type = UTType(filenameExtension: ext), !type.isDynamic,
              let description = type.localizedDescription else { return ".\(ext) file" }
        return description
    }

    static func isCustom(_ category: FileCategory) -> Bool { category.id.hasPrefix(categoryPrefix) }
}
