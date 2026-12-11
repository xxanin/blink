import AppKit
import BlinkCore
import Darwin

final class ProcessProvider: Provider {
    struct Proc {
        let pid: pid_t
        let name: String
        let path: String?
        let uid: uid_t
        let app: NSRunningApplication? // only regular (Dock) apps; helpers count as processes
        let bundlePath: String?
        let memory: UInt64? // nil for other users' processes
    }

    private struct Scored {
        let process: Proc
        let score: Double
    }

    static let pathBufferSize = 4 * Int(MAXPATHLEN)
    private static let appBoost = 100_000.0
    private static let appMatchBonus = 5.0
    private static let pidMatchScore = 1000.0
    private static let bytesPerMB = 1_048_576.0
    private static let maxRows = 60
    private static let processListSlack = 32

    private var snapshot: [Proc]?
    private var killed = Set<pid_t>()

    func panelDidHide() {
        snapshot = nil
        killed.removeAll()
    }

    func results(for query: String) -> [ResultItem] {
        if snapshot == nil { snapshot = Self.listProcesses() }
        let procs = snapshot!.filter { !killed.contains($0.pid) }

        let scored = procs.compactMap { process in
            Self.score(process, query: query).map { Scored(process: process, score: $0) }
        }.sorted { $0.score > $1.score }
        return scored.prefix(Self.maxRows).map { item(for: $0.process, score: $0.score) }
    }

    private static func score(_ p: Proc, query: String) -> Double? {
        if query.isEmpty {
            let megabytes = Double(p.memory ?? 0) / bytesPerMB
            return (p.app != nil ? appBoost : 0) + megabytes
        }
        if let nameScore = FuzzyMatcher.score(query, p.name) {
            return nameScore + (p.app != nil ? appMatchBonus : 0)
        }
        if let pid = Int32(query), pid == p.pid { return pidMatchScore }
        return nil
    }

    private func item(for p: Proc, score: Double) -> ResultItem {
        var parts = ["PID \(p.pid)"]
        if let memory = p.memory {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory))
        }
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
            // Root's or another user's: ask for admin rights through the standard system prompt.
            let script = "do shell script \"kill -\(signal) \(p.pid)\" with administrator privileges"
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
            if error == nil { killed.insert(p.pid) }
            return .hide
        }
        NSSound.beep()
        return .refresh
    }

    static func listProcesses() -> [Proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var buf = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + processListSlack)
        size = buf.count * stride
        guard sysctl(&mib, u_int(mib.count), &buf, &size, nil, 0) == 0 else { return [] }
        let count = size / stride

        var apps: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications { apps[app.processIdentifier] = app }

        let me = getpid()
        var out: [Proc] = []
        out.reserveCapacity(count)
        var pathBuf = [CChar](repeating: 0, count: pathBufferSize)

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
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private static var userNames: [uid_t: String] = [:]
    static func userName(_ uid: uid_t) -> String {
        if let cached = userNames[uid] { return cached }
        let name = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "uid \(uid)"
        userNames[uid] = name
        return name
    }
}
