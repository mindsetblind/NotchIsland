// notchisland-hook — bridge between Claude Code hooks and NotchIsland.
//
// Claude Code runs this on every hook event with the event JSON on stdin. It forwards the event to
// the running island over a Unix socket. For PermissionRequest it waits for the island's answer and
// prints it (Claude Code reads the decision from stdout). If the island isn't running, or anything
// goes wrong, it exits 0 with no output, so Claude Code simply carries on as usual — never blocked.
import Foundation

let socketPath = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/NotchIsland/claude.sock").path

func quietExit() -> Never { exit(0) }

let input = FileHandle.standardInput.readDataToEndOfFile()
guard var event = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] else { quietExit() }

/// Parent process chain, so the island can bring the right terminal/app window to the front.
func ancestorPIDs() -> [Int32] {
    var pids: [Int32] = []
    var pid = getppid()
    while pid > 1, pids.count < 16 {
        pids.append(pid)
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
        pid = info.kp_eproc.e_ppid
    }
    return pids
}
event["ancestor_pids"] = ancestorPIDs()
// `--source codex` when Codex runs us (same hook format as Claude Code); default is Claude Code.
if let i = CommandLine.arguments.firstIndex(of: "--source"), i + 1 < CommandLine.arguments.count {
    event["agent"] = CommandLine.arguments[i + 1]
}

let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { quietExit() }
// The island may hang up before the whole event is written: that must not kill the hook with a signal.
var noSignal: Int32 = 1
setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let pathBytes = Array(socketPath.utf8CString)
guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { quietExit() }
withUnsafeMutableBytes(of: &addr.sun_path) { raw in
    pathBytes.withUnsafeBytes { raw.copyMemory(from: $0) }
}
let connected = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
    }
}
guard connected == 0 else { quietExit() }   // island not running

guard var payload = try? JSONSerialization.data(withJSONObject: event) else { quietExit() }
payload.append(0x0A)
_ = payload.withUnsafeBytes { write(fd, $0.baseAddress, payload.count) }

guard event["hook_event_name"] as? String == "PermissionRequest" else {
    close(fd)
    quietExit()
}

// Wait for the decision line (the island closes the socket without one = "answer in the terminal").
var response = Data()
var buffer = [UInt8](repeating: 0, count: 4096)
while true {
    let n = read(fd, &buffer, buffer.count)
    if n <= 0 { break }
    response.append(contentsOf: buffer[0..<n])
    if buffer[0..<n].contains(0x0A) { break }
}
close(fd)
// Only a decision goes to the agent; "the event was too long" and the like is not one.
if let line = String(data: response, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
   let answer = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
   answer["hookSpecificOutput"] != nil {
    print(line)
}
exit(0)
