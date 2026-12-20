import AppKit
import AVFoundation
import ImageIO
import NotchIslandCore
import PDFKit
import UniformTypeIdentifiers

/// Turns a file into another format with macOS's own converters. The result is a new file next to the
/// original (several PDF pages become a folder of pictures); the original is never changed.
enum ShelfConverter {
    static let longestGIF = 30.0

    static func convert(_ url: URL, to format: ConvertFormat) async throws -> URL {
        let base = url.deletingPathExtension()
        // Pages of a PDF: a folder, unless there is just one.
        if ConvertFormat.source(extension: url.pathExtension) == .pdf, format != .txt {
            return try await Task.detached(priority: .userInitiated) { try await pages(of: url, base: base, format) }.value
        }
        return try await deliver(beside: url, as: base, format.rawValue) { try await write(url, to: $0, format) }
    }

    /// Makes the file in a private folder on the same disk and only then gives it a free name next to the
    /// original: no half-written files, and two jobs at once can't take the same name.
    static func deliver(beside url: URL, as base: URL, _ ext: String, make: (URL) async throws -> Void) async throws -> URL {
        let room = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: room) }
        let made = room.appendingPathComponent(base.lastPathComponent + (ext.isEmpty ? "" : "." + ext))
        try await make(made)
        guard FileManager.default.fileExists(atPath: made.path) else { throw ShelfTool.Failure.failed }
        return try FreeName.place(made, as: base, ext)
    }

    private static func write(_ url: URL, to out: URL, _ format: ConvertFormat) async throws {
        switch (ConvertFormat.source(extension: url.pathExtension), format) {
        case (.image, _):
            try await Task.detached(priority: .userInitiated) { try image(url, to: out, format) }.value
        case (.drawing, _):
            try await drawing(url, to: out, format)
        case (.video, .gif):
            try await gif(url, to: out)
        case (.video, _):
            try await export(url, to: out, audioOnly: format == .m4a)
        case (.audio, _):
            try await run("/usr/bin/afconvert", format == .wav ? ["-f", "WAVE", "-d", "LEI16", url.path, out.path]
                                                               : ["-f", "m4af", "-d", "aac", "-b", "256000", url.path, out.path],
                          fallback: format == .m4a ? ["-f", "m4af", "-d", "aac", url.path, out.path] : nil)
        case (.pdf, _):
            guard let text = PDFDocument(url: url)?.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ShelfTool.Failure.noText
            }
            try text.write(to: out, atomically: true, encoding: .utf8)
        case (.text, .pdf):
            try await printText(url, to: out)
        case (.text, _):
            // textutil doesn't know Markdown: it's plain text.
            let plain = ["md", "markdown"].contains(url.pathExtension.lowercased()) ? ["-format", "txt", "-inputencoding", "UTF-8"] : []
            try await run("/usr/bin/textutil", ["-convert", format.rawValue, "-encoding", "UTF-8"] + plain + ["-output", out.path, "--", url.path])
        case (nil, _):
            throw ShelfTool.Failure.unreadable
        }
    }

    // MARK: Pictures

    private static func image(_ url: URL, to out: URL, _ format: ConvertFormat) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else { throw ShelfTool.Failure.unreadable }
        if format == .jpg || format == .heic {
            let type = format == .jpg ? UTType.jpeg : .heic
            guard let dst = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else { throw ShelfTool.Failure.failed }
            CGImageDestinationAddImageFromSource(dst, src, 0, [kCGImageDestinationLossyCompressionQuality: 0.9,
                                                               kCGImageDestinationBackgroundColor: CGColor.white] as CFDictionary)
            guard CGImageDestinationFinalize(dst) else { throw ShelfTool.Failure.failed }
            return
        }
        // Photos are stored sideways with a "turn me" mark that PNG and PDF viewers ignore: turn the pixels.
        let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let side = max(p?[kCGImagePropertyPixelWidth] as? Int ?? 0, p?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard side > 0, let upright = CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { throw ShelfTool.Failure.unreadable }
        if format == .png { return try save(upright, to: out, .png) }
        try pdf(to: out, size: CGSize(width: upright.width, height: upright.height)) { $0.draw(upright, in: $1) }
    }

    @MainActor private static func drawing(_ url: URL, to out: URL, _ format: ConvertFormat) throws {
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { throw ShelfTool.Failure.unreadable }
        func draw(_ ctx: CGContext, _ rect: CGRect) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            image.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
        }
        if format == .pdf { return try pdf(to: out, size: image.size, draw) }
        // Vector: draw it big enough to be useful.
        let k = max(1, 1024 / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * k).rounded(), height: (image.size.height * k).rounded())
        guard let ctx = bitmap(size) else { throw ShelfTool.Failure.failed }
        draw(ctx, CGRect(origin: .zero, size: size))
        guard let cg = ctx.makeImage() else { throw ShelfTool.Failure.failed }
        try save(cg, to: out, .png)
    }

    private static func pages(of url: URL, base: URL, _ format: ConvertFormat) async throws -> URL {
        guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0 else { throw ShelfTool.Failure.unreadable }
        let many = doc.pageCount > 1
        return try await deliver(beside: url, as: many ? URL(fileURLWithPath: base.path + " " + format.title) : base, many ? "" : format.rawValue) { out in
            if many { try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false) }
            let digits = String(doc.pageCount).count
            for i in 0..<doc.pageCount {
                try autoreleasepool {
                    guard let page = doc.page(at: i) else { throw ShelfTool.Failure.failed }
                    let box = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
                    let k = 200.0 / 72   // 200 dpi
                    let size = CGSize(width: ((turned ? box.height : box.width) * k).rounded(), height: ((turned ? box.width : box.height) * k).rounded())
                    guard let ctx = bitmap(size) else { throw ShelfTool.Failure.failed }
                    ctx.setFillColor(.white)
                    ctx.fill(CGRect(origin: .zero, size: size))
                    ctx.scaleBy(x: k, y: k)
                    page.draw(with: .cropBox, to: ctx)
                    guard let cg = ctx.makeImage() else { throw ShelfTool.Failure.failed }
                    let name = String(format: "%0\(digits)d", i + 1) + "." + format.rawValue
                    try save(cg, to: many ? out.appendingPathComponent(name) : out, format == .png ? .png : .jpeg)
                }
            }
        }
    }

    private static func bitmap(_ size: CGSize) -> CGContext? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        return CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func save(_ image: CGImage, to out: URL, _ type: UTType) throws {
        guard let dst = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else { throw ShelfTool.Failure.failed }
        CGImageDestinationAddImage(dst, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw ShelfTool.Failure.failed }
    }

    private static func pdf(to out: URL, size: CGSize, _ draw: (CGContext, CGRect) -> Void) throws {
        var box = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(out as CFURL, mediaBox: &box, nil) else { throw ShelfTool.Failure.failed }
        ctx.beginPDFPage(nil)
        draw(ctx, box)
        ctx.endPDFPage()
        ctx.closePDF()
    }

    // MARK: Video and sound

    private static func export(_ url: URL, to out: URL, audioOnly: Bool) async throws {
        let asset = AVURLAsset(url: url)
        if audioOnly, try await asset.loadTracks(withMediaType: .audio).isEmpty { throw ShelfTool.Failure.noSound }
        guard let session = AVAssetExportSession(asset: asset, presetName: audioOnly ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality) else {
            throw ShelfTool.Failure.unreadable
        }
        session.outputURL = out
        session.outputFileType = audioOnly ? .m4a : .mp4
        session.shouldOptimizeForNetworkUse = true
        await session.export()
        guard session.status == .completed else { throw session.error ?? ShelfTool.Failure.failed }
    }

    /// 12 frames a second, at most 640 points on the long side: GIFs grow fast.
    private static func gif(_ url: URL, to out: URL) async throws {
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0, try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw ShelfTool.Failure.unreadable }
        guard seconds <= longestGIF + 0.5 else { throw ShelfTool.Failure.tooLong }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        let half = CMTime(value: 1, timescale: 24)
        generator.requestedTimeToleranceBefore = half
        generator.requestedTimeToleranceAfter = half
        let count = max(1, Int(seconds * 12))
        guard let dst = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw ShelfTool.Failure.failed }
        CGImageDestinationSetProperties(dst, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        // GIF counts in hundredths of a second: 8, 8, 9… keeps the real speed.
        func tick(_ i: Int) -> Int { Int((Double(i) * 100 / 12).rounded()) }
        var last: CGImage?
        for i in 0..<count {
            if let frame = try? await generator.image(at: CMTime(value: CMTimeValue(i), timescale: 12)).image { last = frame }
            guard let last else { throw ShelfTool.Failure.unreadable }
            CGImageDestinationAddImage(dst, last, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: Double(tick(i + 1) - tick(i)) / 100]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(dst) else { throw ShelfTool.Failure.failed }
    }

    // MARK: Documents

    /// Pages laid out by the text system on A4. Simple formatting stays, complex Word layout doesn't.
    @MainActor private static func printText(_ url: URL, to out: URL) throws {
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        let ext = url.pathExtension.lowercased()
        let plain = ["txt", "md", "markdown"].contains(ext)
        if plain { options = [.documentType: NSAttributedString.DocumentType.plain] }
        if ["html", "htm"].contains(ext) { options = [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue] }
        let text: NSMutableAttributedString
        if plain, let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            text = NSMutableAttributedString(string: utf8)
        } else {
            guard let read = try? NSMutableAttributedString(url: url, options: options, documentAttributes: nil) else { throw ShelfTool.Failure.unreadable }
            text = read
        }
        guard text.length > 0 else { throw ShelfTool.Failure.noText }
        // Not the system font: its "к" copies out of the PDF as another letter.
        if plain { text.addAttribute(.font, value: NSFont(name: "Helvetica Neue", size: 11) ?? .userFont(ofSize: 11)!, range: NSRange(location: 0, length: text.length)) }

        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 595, height: 842)
        (info.leftMargin, info.rightMargin, info.topMargin, info.bottomMargin) = (56, 56, 56, 56)
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 595 - 112, height: 10))
        view.appearance = NSAppearance(named: .aqua)   // black text on paper, whatever the island's look
        view.isVerticallyResizable = true
        view.textContainerInset = .zero
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        let job = NSPrintOperation(view: view, printInfo: info)
        job.showsPrintPanel = false
        job.showsProgressPanel = false
        guard job.run() else { throw ShelfTool.Failure.failed }
    }

    private static func run(_ tool: String, _ arguments: [String], fallback: [String]? = nil) async throws {
        try await Task.detached(priority: .userInitiated) {
            for args in [arguments, fallback].compactMap({ $0 }) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: tool)
                p.arguments = args
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try p.run()
                p.waitUntilExit()
                if p.terminationStatus == 0 { return }
            }
            throw ShelfTool.Failure.failed
        }.value
    }
}
