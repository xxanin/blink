import Foundation

/// `Blink --menu [-p prompt]`: a dmenu-compatible picker for scripts. The command reads options from stdin,
/// hands them to the running Blink over a Unix socket and prints the chosen line (exit 1 when dismissed).
/// With no options it asks for text instead and prints what was typed.
///
/// Wire format — to Blink: the prompt line, then one option per line, then EOF. Back: the choice, or nothing.
enum Menu {
    static let socketPath = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Blink/menu.sock").path

    /// The command-line side. Runs before NSApplication starts, so it's quick and never shows a Dock icon.
    static func runClient(_ args: [String]) -> Never {
        var prompt = ""
        var i = 0
        while i < args.count {
            switch args[i] {
            case "-p" where i + 1 < args.count: prompt = args[i + 1]; i += 1
            case "-l", "-fn", "-nb", "-nf", "-sb", "-sf", "-m", "-w": i += 1 // dmenu styling; Blink sizes itself
            default: break // -i, -b, -f…
            }
            i += 1
        }
        let input = FileHandle.standardInput.readDataToEndOfFile()

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = address()
        let connected = fd >= 0 && withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        } == 0
        guard connected else {
            FileHandle.standardError.write(Data("blink: Blink isn't running\n".utf8))
            exit(2)
        }
        var request = Data((prompt.replacingOccurrences(of: "\n", with: " ") + "\n").utf8)
        request.append(input)
        writeAll(fd, request)
        shutdown(fd, SHUT_WR)
        let reply = readAll(fd) ?? Data()
        close(fd)
        guard !reply.isEmpty else { exit(1) }
        FileHandle.standardOutput.write(reply)
        exit(0)
    }

    static func address() -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            let bytes = Array(socketPath.utf8.prefix(buf.count - 1))
            buf.copyBytes(from: bytes)
        }
        return addr
    }

    /// Reads to EOF; nil on error or timeout.
    static func readAll(_ fd: Int32) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n == 0 { return data }
            if n < 0 { if errno == EINTR { continue }; return nil }
            data.append(buf, count: n)
        }
    }

    static func writeAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n <= 0 { return }
                offset += n
            }
        }
    }
}

/// The Blink side of `Blink --menu`: accepts connections and hands each request to `onRequest` on the main thread.
final class MenuServer {
    /// Show `options`; call `reply` once with the chosen line, or nil when dismissed.
    var onRequest: (_ prompt: String, _ options: [String], _ reply: @escaping (String?) -> Void) -> Void = { $2(nil) }
    private var source: DispatchSourceRead?

    func start() {
        let path = Menu.socketPath
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = Menu.address()
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard fd >= 0, bound == 0, listen(fd, 4) == 0 else {
            if fd >= 0 { close(fd) }
            return
        }
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        src.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            // A script killed mid-menu must not take Blink down with SIGPIPE.
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // A client that never sends EOF times out instead of blocking later requests.
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            DispatchQueue.global(qos: .userInitiated).async {
                guard let request = Menu.readAll(client) else { close(client); return }
                var lines = String(decoding: request, as: UTF8.self).components(separatedBy: "\n")
                let prompt = lines.removeFirst()
                let options = lines.filter { !$0.isEmpty }
                DispatchQueue.main.async {
                    guard let self else { close(client); return }
                    var replied = false
                    self.onRequest(prompt, options) { choice in
                        guard !replied else { return }
                        replied = true
                        if let choice { Menu.writeAll(client, Data((choice + "\n").utf8)) }
                        close(client)
                    }
                }
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }
}
