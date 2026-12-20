import Foundation
import UniformTypeIdentifiers

/// What a file on the Shelf can be turned into, using only what macOS itself can read and write.
public enum ConvertFormat: String, CaseIterable, Sendable {
    case jpg, png, heic, pdf, mp4, gif, m4a, wav, docx, txt

    public var title: String { rawValue.uppercased() }

    public enum Source: Equatable, Sendable { case image, drawing, video, audio, pdf, text }

    public static func source(extension ext: String) -> Source? {
        let ext = ext.lowercased()
        if ["md", "markdown", "odt", "docx", "doc", "rtf", "rtfd", "txt", "html", "htm"].contains(ext) { return .text }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .svg) { return .drawing }
        if type.conforms(to: .image) { return .image }
        // Other containers (mkv, avi, webm) macOS can't open.
        if type.conforms(to: .mpeg4Movie) || type.conforms(to: .quickTimeMovie) || ext == "m4v" { return .video }
        if ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf"].contains(ext) { return .audio }
        return nil
    }

    /// Never offers the format the file already has.
    public static func available(extension ext: String) -> [ConvertFormat] {
        let all: [ConvertFormat]
        switch source(extension: ext) {
        case .image: all = [.jpg, .png, .heic, .pdf]
        case .drawing: all = [.png, .pdf]
        case .video: all = [.mp4, .gif, .m4a]
        case .audio: all = [.m4a, .wav]
        case .pdf: all = [.jpg, .png, .txt]
        case .text: all = [.pdf, .docx, .txt]
        case nil: all = []
        }
        let own = ["jpeg": "jpg", "heif": "heic"][ext.lowercased()] ?? ext.lowercased()
        return all.filter { $0.rawValue != own }
    }
}

public enum FreeName {
    /// Never overwrites: "фото.jpg", "фото 2.jpg"… An empty extension makes a folder name.
    public static func url(_ base: URL, _ ext: String, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var n = 1
        while true {
            let name = base.lastPathComponent + (n == 1 ? "" : " \(n)") + (ext.isEmpty ? "" : "." + ext)
            let url = base.deletingLastPathComponent().appendingPathComponent(name)
            if !exists(url) { return url }
            n += 1
        }
    }
}
