import Foundation

/// The shell command written into the agents' hook files, and the answer `notchisland-hook` may print.
public enum HookCommand {
    /// Single quotes keep everything as is; a quote inside the path closes them, stands alone and opens them again.
    public static func make(path: String, source: String? = nil) -> String {
        let quoted = "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        return source.map { quoted + " --source " + $0 } ?? quoted
    }

    /// The program in a command made by `make` (or a bare path without spaces); nil when it's something else.
    public static func path(in command: String) -> String? {
        guard command.hasPrefix("'") else { return command.split(separator: " ").first.map(String.init) }
        let escape = #"'\''"#
        var rest = command.dropFirst(), path = ""
        while let quote = rest.firstIndex(of: "'") {
            path += rest[..<quote]
            guard rest[quote...].hasPrefix(escape) else { return path }
            path += "'"
            rest = rest[rest.index(quote, offsetBy: escape.count)...]
        }
        return nil
    }
}
