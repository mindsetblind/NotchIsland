import Foundation

/// Tells a file that came from outside from one made on this Mac. Browsers, messengers and AirDrop mark
/// what they save; Finder, Terminal and editors don't.
public enum DownloadedFile {
    static let quarantine = "com.apple.quarantine"
    static let source = "com.apple.metadata:kMDItemWhereFroms"

    public static func isDownload(_ url: URL) -> Bool {
        has(quarantine, url) || has(source, url)
    }

    private static func has(_ name: String, _ url: URL) -> Bool {
        getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }
}
