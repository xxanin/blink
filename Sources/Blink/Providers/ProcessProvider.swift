import AppKit
import BlinkCore
import Darwin

/// Lists running processes (GUI apps + BSD processes) and kills them.
/// Active only in "kill" mode — the controller routes `kill <name>` queries here.
final class ProcessProvider: Provider {
    struct Proc {
        let pid: pid_t
        let name: String
        let path: String?
        let uid: uid_t
        let app: NSRunningApplication? // only regular (Dock) apps; helpers are treated as processes
        let bundlePath: String? // icon source for apps; goes through the shared icon cache
        let memory: UInt64? // resident bytes; nil if not readable (other users' processes)
    }

    private var snapshot: [Proc]?
    private var killed = Set<pid_t>()

    func panelDidHide() {
        snapshot = nil
        killed.removeAll()
    }

    func results(for query: String) -> [ResultItem] {
        if snapshot == nil { snapshot = Self.listProcesses() }
        let procs = snapshot!.filter { !killed.contains($0.pid) }

        var scored: [(Proc, Double)] = []
        for p in procs {
            if query.isEmpty {
                // Apps first, then heaviest processes.
                let mem = Double(p.memory ?? 0) / 1_048_576
                scored.append((p, (p.app != nil ? 100_000 : 0) + mem))
            } else if let s = FuzzyMatcher.score(query, p.name) {
                scored.append((p, s + (p.app != nil ? 5 : 0)))
            } else if let pid = Int32(query), pid == p.pid {
                scored.append((p, 1000))
            }
        }
        scored.sort { $0.1 > $1.1 }
        return scored.prefix(60).map { item(for: $0.0, score: $0.1) }
    }

    private func item(for p: Proc, score: Double) -> ResultItem {
        var parts = ["PID \(p.pid)"]
        if let m = p.memory { parts.append(ByteCountFormatter.string(fromByteCount: Int64(m), countStyle: .memory)) }
        if p.uid != getuid() { parts.append(Self.userName(p.uid)) }

        let icon: ResultItem.Icon
        if let bundle = p.bundlePath ?? p.path.flatMap(Self.enclosingAppPath) {
            icon = .file(bundle)
        } else {
            icon = .image(Icons.tile("gearshape.fill", .systemGray))
        }

        return ResultItem(
            title: p.name,
            subtitle: parts.joined(separator: " · "),
            icon: icon,
            actionHint: p.app != nil ? "Quit · ⇧↩ Force Quit" : "Kill · ⇧↩ Kill -9",
            score: score,
            perform: { [weak self] force in
                self?.kill(p, force: force) ?? .hide
            }
        )
    }

    private func kill(_ p: Proc, force: Bool) -> ResultItem.Outcome {
        if let app = p.app, p.uid == getuid() {
            _ = force ? app.forceTerminate() : app.terminate()
            killed.insert(p.pid)
            return .refresh
        }
        let signal = force ? SIGKILL : SIGTERM
        if Darwin.kill(p.pid, signal) == 0 {
            killed.insert(p.pid)
            return .refresh
        }
        if errno == EPERM {
            // Not ours (root/other user) — ask for admin rights via the standard system prompt.
            let script = "do shell script \"kill -\(signal) \(p.pid)\" with administrator privileges"
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            if error == nil { killed.insert(p.pid) }
            return .hide
        }
        NSSound.beep()
        return .refresh
    }

    // MARK: - Process enumeration

    static func listProcesses() -> [Proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var buf = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = buf.count * stride
        guard sysctl(&mib, 4, &buf, &size, nil, 0) == 0 else { return [] }
        let count = size / stride

        var apps: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications { apps[app.processIdentifier] = app }

        let me = getpid()
        var out: [Proc] = []
        out.reserveCapacity(count)
        var pathBuf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))

        for i in 0..<count {
            let kp = buf[i]
            let pid = kp.kp_proc.p_pid
            guard pid > 0, pid != me else { continue }

            let path: String? = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0
                ? String(cString: pathBuf) : nil
            let comm = withUnsafeBytes(of: kp.kp_proc.p_comm) { raw in
                String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
            }
            let running = apps[pid]
            let app = running?.activationPolicy == .regular ? running : nil
            let name = running?.localizedName
                ?? path.map { ($0 as NSString).lastPathComponent }
                ?? comm

            var info = proc_taskinfo()
            let infoSize = Int32(MemoryLayout<proc_taskinfo>.size)
            let memory: UInt64? = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, infoSize) == infoSize
                ? info.pti_resident_size : nil

            out.append(Proc(pid: pid, name: name, path: path, uid: kp.kp_eproc.e_ucred.cr_uid,
                            app: app, bundlePath: running?.bundleURL?.path, memory: memory))
        }
        return out
    }

    static func enclosingAppPath(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    private static var userNames: [uid_t: String] = [:]
    static func userName(_ uid: uid_t) -> String {
        if let n = userNames[uid] { return n }
        let n = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "uid \(uid)"
        userNames[uid] = n
        return n
    }
}
