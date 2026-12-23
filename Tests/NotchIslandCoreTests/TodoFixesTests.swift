import Foundation
import Testing
@testable import NotchIslandCore

/// Open items of TODO.md, fixed 2026-12-23.
@Suite struct TodoFixesTests {
    private func copy(_ pid: Int32, _ launched: Double?) -> SingleInstance.Copy {
        .init(pid: pid, launched: launched.map(Date.init(timeIntervalSince1970:)))
    }

    @Test func theLaterCopyStepsAside() {
        let old = copy(900, 10), new = copy(100, 20)
        #expect(SingleInstance.earlier(than: new, among: [new, old]) == old)
        #expect(SingleInstance.earlier(than: old, among: [new, old]) == nil)
        #expect(SingleInstance.earlier(than: old, among: [old]) == nil)
    }

    @Test func twoCopiesStartedTogetherNeverBothLeave() {
        for launched in [5.0, nil] {
            let a = copy(1, launched), b = copy(2, launched)
            #expect(SingleInstance.earlier(than: a, among: [a, b]) == nil)
            #expect(SingleInstance.earlier(than: b, among: [a, b]) == a)
        }
    }

    @Test func aQuoteInThePathSurvivesTheShell() throws {
        let path = "/tmp/Ivan's Apps/it''s/notchisland-hook"
        let command = HookCommand.make(path: path, source: "codex")
        let shell = Process(), out = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "printf '%s|' " + command]
        shell.standardOutput = out
        try shell.run()
        shell.waitUntilExit()
        #expect(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == path + "|--source|codex|")
        #expect(HookCommand.path(in: command) == path)
    }

    @Test func thePathIsReadBackFromACommand() {
        #expect(HookCommand.path(in: "'/Applications/NotchIsland.app/Contents/MacOS/notchisland-hook'")
                == "/Applications/NotchIsland.app/Contents/MacOS/notchisland-hook")
        #expect(HookCommand.path(in: "/usr/local/bin/notchisland-hook --source codex") == "/usr/local/bin/notchisland-hook")
        #expect(HookCommand.path(in: "'/never/closed") == nil)
    }

    @Test func onlyMarkedFilesCountAsDownloads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func made(_ name: String, _ attribute: String?) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            if let attribute { #expect(setxattr(url.path, attribute, "x", 1, 0, 0) == 0) }
            return url
        }
        #expect(!DownloadedFile.isDownload(dir))
        #expect(!DownloadedFile.isDownload(try made("notes.txt", nil)))
        #expect(DownloadedFile.isDownload(try made("a.zip", "com.apple.quarantine")))
        #expect(DownloadedFile.isDownload(try made("b.pdf", "com.apple.metadata:kMDItemWhereFroms")))
        #expect(!DownloadedFile.isDownload(dir.appendingPathComponent("gone")))
    }

    @Test func usageKeepsExactlyTheDaysItPromises() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var log = UsageLog()
        for back in 0..<200 { log.record("x", at: now.addingTimeInterval(-Double(back) * 86400), calendar: utc) }
        log.prune(now: now, calendar: utc)
        #expect(log.days.count == log.keepDays)
    }
}
