import AppKit
import CoreImage
import NotchIslandCore
import UniformTypeIdentifiers
import Vision

/// Quick tools on the Shelf; changing the format is in ShelfConverter. The result is a new file next to the original, which is never changed.
enum ShelfTool: String, CaseIterable {
    case removeBackground, zip

    var title: String {
        switch self {
        case .removeBackground: return "Без фона"
        case .zip: return "Архив"
        }
    }

    static func available(for url: URL) -> [ShelfTool] {
        let type = UTType(filenameExtension: url.pathExtension)
        guard type?.conforms(to: .image) == true, type?.conforms(to: .svg) != true else { return [.zip] }
        return [.removeBackground, .zip]
    }

    enum Failure: LocalizedError {
        case unreadable, nothingFound, noSound, noText, noNotes, tooLong, failed
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Файл не читается"
            case .nothingFound: return "На фото нет объекта"
            case .noSound: return "В видео нет звука"
            case .noText: return "В файле нет текста"
            case .noNotes: return "Мелодии не слышно"
            case .tooLong: return "GIF — только до \(Int(ShelfConverter.longestGIF)) секунд"
            case .failed: return "Не получилось"
            }
        }
    }

    func run(_ url: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let base = url.deletingPathExtension()
            switch self {
            case .zip:
                return try await ShelfConverter.deliver(beside: url, as: base, "zip") { out in
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", url.path, out.path]
                    try p.run()
                    p.waitUntilExit()
                    guard p.terminationStatus == 0 else { throw Failure.failed }
                }
            case .removeBackground:
                guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { throw Failure.unreadable }
                let handler = VNImageRequestHandler(ciImage: image)
                let request = VNGenerateForegroundInstanceMaskRequest()
                try handler.perform([request])
                guard let result = request.results?.first, !result.allInstances.isEmpty else { throw Failure.nothingFound }
                let cut = CIImage(cvPixelBuffer: try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false))
                let name = base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + " без фона")
                return try await ShelfConverter.deliver(beside: url, as: name, "png") { out in
                    try CIContext().writePNGRepresentation(of: cut, to: out, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                }
            }
        }.value
    }
}
