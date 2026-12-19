import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Quick conversions on the Shelf. The result is a new file next to the original, which is never changed.
enum ShelfTool: String, CaseIterable {
    case removeBackground, jpeg, zip

    var title: String {
        switch self {
        case .removeBackground: return "Убрать фон"
        case .jpeg: return "В JPG"
        case .zip: return "Архив"
        }
    }

    static func available(for url: URL) -> [ShelfTool] {
        let type = UTType(filenameExtension: url.pathExtension)
        guard type?.conforms(to: .image) == true, type?.conforms(to: .svg) != true else { return [.zip] }
        return type?.conforms(to: .jpeg) == true ? [.removeBackground, .zip] : [.removeBackground, .jpeg, .zip]
    }

    enum Failure: LocalizedError {
        case unreadable, nothingFound, failed
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Файл не читается"
            case .nothingFound: return "На фото нет объекта"
            case .failed: return "Не получилось"
            }
        }
    }

    func run(_ url: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let base = url.deletingPathExtension()
            switch self {
            case .zip:
                let out = Self.free(url.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent), "zip")
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, out.path]
                try p.run()
                p.waitUntilExit()
                guard p.terminationStatus == 0 else { throw Failure.failed }
                return out
            case .jpeg:
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else { throw Failure.unreadable }
                let out = Self.free(base, "jpg")
                guard let dst = CGImageDestinationCreateWithURL(out as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw Failure.failed }
                CGImageDestinationAddImageFromSource(dst, src, 0, [kCGImageDestinationLossyCompressionQuality: 0.9,
                                                                   kCGImageDestinationBackgroundColor: CGColor.white] as CFDictionary)
                guard CGImageDestinationFinalize(dst) else { throw Failure.failed }
                return out
            case .removeBackground:
                guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { throw Failure.unreadable }
                let handler = VNImageRequestHandler(ciImage: image)
                let request = VNGenerateForegroundInstanceMaskRequest()
                try handler.perform([request])
                guard let result = request.results?.first, !result.allInstances.isEmpty else { throw Failure.nothingFound }
                let cut = CIImage(cvPixelBuffer: try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false))
                let out = Self.free(base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + " без фона"), "png")
                try CIContext().writePNGRepresentation(of: cut, to: out, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                return out
            }
        }.value
    }

    /// Never overwrites: "фото.jpg", "фото 2.jpg"…
    private static func free(_ base: URL, _ ext: String) -> URL {
        var n = 1
        while true {
            let url = base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + (n == 1 ? "" : " \(n)") + "." + ext)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }
}
