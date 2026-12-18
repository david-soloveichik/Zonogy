/// Sends commands to the server that the Dock patch runs inside Dock (Native/InstantMinimize/dock_commands.m):
/// one command per connection over a Unix socket in the user's temporary folder.
import Darwin
import Foundation

enum DockCommandSocket {
    /// The sub-level that puts a window below every other window of its level (yabai's "below"
    /// layer, `CGWindowLevelForKey(kCGBackstopMenuLevelKey)`).
    static let belowSubLevel = -20

    /// The command server's version, which its ping reply carries (COMMAND_PROTOCOL_VERSION in
    /// dock_commands.m): a patch kept from an earlier version may lack commands this one sends.
    private static let protocolVersion = 2

    /// What became of a command.
    enum Outcome {
        /// Dock never got it: no server answers, or the connection failed.
        case notSent
        /// Dock made the change.
        case applied
        /// Dock got the command but no reply came in time: it most likely makes the change late.
        case unconfirmed
        /// Dock refused it or failed to make the change (for a window layer: the window has gone).
        case rejected
    }

    #if DEBUG
    /// Lets a development build use a test server already loaded into Dock.
    private static let testServerPath = ProcessInfo.processInfo.environment["ZONOGY_DOCK_SOCKET"]
    #else
    private static let testServerPath: String? = nil
    #endif

    /// Whether commands go to a test server rather than the Dock patch's.
    static var usesTestServer: Bool { testServerPath != nil }

    private static let path: String = {
        if let testServerPath {
            return testServerPath
        }
        var directory = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &directory, directory.count) > 0 else {
            return ""
        }
        return String(cString: directory) + "/com.dsemeas.zonogy.dock"
    }()

    /// Whether this version's command server answers: false when the Dock patch is off, or when Dock
    /// still runs a patch from an earlier version (an update relaunch keeps the patch).
    static var isAvailable: Bool {
        if case .reply(let text) = send("ping") { return text == "pong \(protocolVersion)" }
        return false
    }

    /// Changes a window's sub-level.
    static func setSubLevel(_ level: Int, ofWindow windowNumber: Int) -> Outcome {
        outcome(of: send("sub \(windowNumber) \(level)"))
    }

    /// Zeroes minimize and restore animation durations, or puts Dock's own back.
    static func setAnimationsDisabled(_ disabled: Bool) -> Outcome {
        outcome(of: send("instant \(disabled ? 1 : 0)"))
    }

    private static func outcome(of reply: Reply) -> Outcome {
        switch reply {
        case .notSent:
            return .notSent
        case .noReply:
            return .unconfirmed
        case .reply(let text):
            // "ok <error>": 0 is success.
            let error = text.split(whereSeparator: { $0 == " " || $0 == "=" }).last.flatMap { Int32($0) }
            return text.hasPrefix("ok") && error == 0 ? .applied : .rejected
        }
    }

    private enum Reply {
        case notSent
        case noReply
        case reply(String)
    }

    private static func send(_ request: String) -> Reply {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .notSent }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // A stuck Dock must not stall Zonogy for long.
        var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard !path.isEmpty, path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return .notSent }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            path.withCString { _ = strlcpy(buffer.baseAddress!.assumingMemoryBound(to: CChar.self), $0, buffer.count) }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0,
              (request + "\n").withCString({ write(fd, $0, strlen($0)) }) > 0 else {
            return .notSent
        }
        var reply = [CChar](repeating: 0, count: 64)
        guard read(fd, &reply, reply.count - 1) > 0 else { return .noReply }
        return .reply(String(cString: reply).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
