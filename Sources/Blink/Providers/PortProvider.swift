import AppKit
import BlinkCore
import Darwin

/// `port` mode: TCP ports your processes listen on, read with libproc (no lsof). Type a port number
/// or a process name; ↩ quits or kills the owner, ⇧↩ force quits.
final class PortProvider: Provider {
    struct Listener {
        let port: UInt16
        let pid: pid_t
        let name: String
        let address: String // "localhost", "all interfaces", or the bound IP
        let app: NSRunningApplication?
        let path: String?
    }

    private var snapshot: [Listener]?

    func panelDidHide() { snapshot = nil }

    func results(for query: String) -> [ResultItem] {
        if snapshot == nil { snapshot = Self.listeners() }
        let q = query.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        var scored: [(Listener, Double)] = []
        for l in snapshot! {
            if q.isEmpty {
                scored.append((l, 100_000 - Double(l.port)))
            } else if Int(q) != nil {
                let p = String(l.port)
                if p == q { scored.append((l, 10_000)) } else if p.hasPrefix(q) { scored.append((l, 1000 - Double(p.count))) }
            } else if let s = FuzzyMatcher.score(q, l.name) {
                scored.append((l, s))
            }
        }
        scored.sort { $0.1 > $1.1 }
        if scored.isEmpty, !q.isEmpty {
            return [ResultItem(title: "Nothing listening on \(q)", subtitle: "Only your own processes are shown",
                               icon: .image(Icons.tile("network", .systemGray)), actionHint: "", score: 0,
                               perform: { _ in .refresh })]
        }
        return scored.prefix(60).map { item($0.0, score: $0.1) }
    }

    private func item(_ l: Listener, score: Double) -> ResultItem {
        let icon: ResultItem.Icon
        if let bundle = l.app?.bundleURL?.path ?? l.path.flatMap(ProcessProvider.enclosingAppPath) {
            icon = .file(bundle)
        } else {
            icon = .image(Icons.tile("network", .systemTeal))
        }
        return ResultItem(
            title: "\(l.port)  \(l.name)",
            subtitle: "PID \(l.pid) · \(l.address)",
            icon: icon,
            actionHint: l.app != nil ? "Quit · ⇧↩ Force Quit" : "Kill · ⇧↩ Kill -9",
            score: score,
            perform: { [weak self] force in
                let ok: Bool
                if let app = l.app {
                    ok = force ? app.forceTerminate() : app.terminate()
                } else {
                    ok = Darwin.kill(l.pid, force ? SIGKILL : SIGTERM) == 0
                }
                guard ok else { NSSound.beep(); return .refresh }
                self?.snapshot?.removeAll { $0.pid == l.pid }
                return .refresh
            }
        )
    }

    // MARK: - libproc

    static func listeners() -> [Listener] {
        let me = getuid()
        var apps: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            apps[app.processIdentifier] = app
        }
        var out: [Listener] = []
        var seen = Set<String>()
        var pathBuf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in allPIDs() where pid > 0 {
            // Other users' sockets can't be read without root anyway.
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
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(n, 0))))
    }

    private static func socketFDs(_ pid: pid_t) -> [Int32] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }
        return fds.prefix(Int(got) / stride).filter { $0.proc_fdtype == PROX_FDTYPE_SOCKET }.map(\.proc_fd)
    }

    private static func address(_ ini: in_sockinfo) -> String {
        if ini.insi_vflag & UInt8(INI_IPV4) != 0 {
            var a = ini.insi_laddr.ina_46.i46a_addr4
            let host = UInt32(bigEndian: a.s_addr)
            if host == 0 { return "all interfaces" }
            if host >> 24 == 127 { return "localhost" }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &a, &buf, socklen_t(buf.count))
            return String(cString: buf)
        }
        var a6 = ini.insi_laddr.ina_6
        let bytes = withUnsafeBytes(of: a6) { Array($0) }
        if bytes.allSatisfy({ $0 == 0 }) { return "all interfaces" }
        if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes.last == 1 { return "localhost" }
        var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        inet_ntop(AF_INET6, &a6, &buf, socklen_t(buf.count))
        return String(cString: buf)
    }
}
