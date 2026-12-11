import AppKit
import BlinkCore
import Darwin

final class PortProvider: Provider {
    struct Listener {
        let port: UInt16
        let pid: pid_t
        let name: String
        let address: String
        let app: NSRunningApplication?
        let path: String?
    }

    private struct Scored {
        let listener: Listener
        let score: Double
    }

    private var snapshot: [Listener]?
    private static let listAllBase = 100_000.0
    private static let prefixBase = 1000.0
    private static let maxRows = 60
    private static let pidListSlack = 64
    private static let fdListSlack = 16
    private static let loopbackNetwork: UInt32 = 127

    func panelDidHide() { snapshot = nil }

    func results(for query: String) -> [ResultItem] {
        if snapshot == nil { snapshot = Self.listeners() }
        let q = query.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        let scored = snapshot!.compactMap { listener in
            Self.score(listener, query: q).map { Scored(listener: listener, score: $0) }
        }.sorted { $0.score > $1.score }
        if scored.isEmpty, !q.isEmpty {
            return [ResultItem(title: "Nothing listening on \(q)", subtitle: "Only your own processes are shown",
                               icon: .image(Icons.tile("network", .systemGray)), actionHint: "", score: 0,
                               perform: { _ in .refresh })]
        }
        return scored.prefix(Self.maxRows).map { item($0.listener, score: $0.score) }
    }

    private static func score(_ listener: Listener, query: String) -> Double? {
        if query.isEmpty { return listAllBase - Double(listener.port) }
        guard Int(query) != nil else { return FuzzyMatcher.score(query, listener.name) }
        let port = String(listener.port)
        if port == query { return ResultItem.topScore }
        if port.hasPrefix(query) { return prefixBase - Double(port.count) }
        return nil
    }

    private func item(_ listener: Listener, score: Double) -> ResultItem {
        let icon: ResultItem.Icon
        if let bundle = listener.app?.bundleURL?.path ?? listener.path.flatMap(ProcessProvider.enclosingAppPath) {
            icon = .file(bundle)
        } else {
            icon = .image(Icons.tile("network", .systemTeal))
        }
        return ResultItem(
            title: "\(listener.port)  \(listener.name)",
            subtitle: "PID \(listener.pid) · \(listener.address)",
            icon: icon,
            actionHint: listener.app != nil ? "Quit · ⇧↩ Force Quit" : "Kill · ⇧↩ Kill -9",
            score: score,
            perform: { [weak self] force in
                let ok: Bool
                if let app = listener.app {
                    ok = force ? app.forceTerminate() : app.terminate()
                } else {
                    ok = Darwin.kill(listener.pid, force ? SIGKILL : SIGTERM) == 0
                }
                guard ok else { NSSound.beep(); return .refresh }
                self?.snapshot?.removeAll { $0.pid == listener.pid }
                return .refresh
            }
        )
    }

    static func listeners() -> [Listener] {
        let me = getuid()
        var apps: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            apps[app.processIdentifier] = app
        }
        var out: [Listener] = []
        var seen = Set<String>()
        var pathBuf = [CChar](repeating: 0, count: ProcessProvider.pathBufferSize)
        for pid in allPIDs() where pid > 0 {
            // Other users' sockets can't be read without root.
            var bsd = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &bsd, size) == size, bsd.pbsi_uid == me else { continue }
            var name: String?
            var path: String?
            for fd in socketFDs(pid) {
                var info = socket_fdinfo()
                let infoSize = Int32(MemoryLayout<socket_fdinfo>.size)
                guard proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &info, infoSize) == infoSize,
                      info.psi.soi_kind == SOCKINFO_TCP else { continue }
                let tcp = info.psi.soi_proto.pri_tcp
                guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
                let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
                // IPv4 and IPv6 sockets on one port show once.
                guard seen.insert("\(pid):\(port)").inserted else { continue }
                if name == nil {
                    path = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 ? String(cString: pathBuf) : nil
                    name = apps[pid]?.localizedName ?? path.map { ($0 as NSString).lastPathComponent }
                        ?? withUnsafeBytes(of: bsd.pbsi_comm) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
                }
                out.append(Listener(port: port, pid: pid, name: name!, address: address(tcp.tcpsi_ini),
                                    app: apps[pid], path: path))
            }
        }
        return out
    }

    private static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + pidListSlack)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(n, 0))))
    }

    private static func socketFDs(_ pid: pid_t) -> [Int32] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + fdListSlack)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }
        return fds.prefix(Int(got) / stride).filter { $0.proc_fdtype == PROX_FDTYPE_SOCKET }.map(\.proc_fd)
    }

    private static func address(_ ini: in_sockinfo) -> String {
        if ini.insi_vflag & UInt8(INI_IPV4) != 0 {
            var ipv4 = ini.insi_laddr.ina_46.i46a_addr4
            let host = UInt32(bigEndian: ipv4.s_addr)
            if host == 0 { return "all interfaces" }
            if host >> 24 == loopbackNetwork { return "localhost" }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &ipv4, &buf, socklen_t(buf.count))
            return String(cString: buf)
        }
        var ipv6 = ini.insi_laddr.ina_6
        let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
        if bytes.allSatisfy({ $0 == 0 }) { return "all interfaces" }
        if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes.last == 1 { return "localhost" }
        var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        inet_ntop(AF_INET6, &ipv6, &buf, socklen_t(buf.count))
        return String(cString: buf)
    }
}
