import Foundation
import Testing
@testable import NotchIslandCore

struct ConvertFormatTests {
    @Test func offersWhatFitsTheFile() {
        #expect(ConvertFormat.available(extension: "HEIC") == [.jpg, .png, .pdf])
        #expect(ConvertFormat.available(extension: "webp") == [.jpg, .png, .heic, .pdf])
        #expect(ConvertFormat.available(extension: "svg") == [.png, .pdf])
        #expect(ConvertFormat.available(extension: "mov") == [.mp4, .gif, .m4a])
        #expect(ConvertFormat.available(extension: "mp3") == [.m4a, .wav])
        #expect(ConvertFormat.available(extension: "pdf") == [.jpg, .png, .txt])
        #expect(ConvertFormat.available(extension: "docx") == [.pdf, .txt])
    }

    @Test func neverOffersTheSameFormat() {
        #expect(!ConvertFormat.available(extension: "jpeg").contains(.jpg))
        #expect(!ConvertFormat.available(extension: "mp4").contains(.mp4))
        #expect(!ConvertFormat.available(extension: "m4a").contains(.m4a))
    }

    @Test func offersNothingForWhatMacOSCannotRead() {
        for ext in ["mkv", "zip", "app", "", "swift"] { #expect(ConvertFormat.available(extension: ext).isEmpty) }
    }

    @Test func findsAFreeName() {
        let base = URL(fileURLWithPath: "/a/фото")
        let taken: Set<String> = ["/a/фото.jpg", "/a/фото 2.jpg"]
        #expect(FreeName.url(base, "jpg") { taken.contains($0.path) }.path == "/a/фото 3.jpg")
        #expect(FreeName.url(base, "") { _ in false }.path == "/a/фото")
    }
}
