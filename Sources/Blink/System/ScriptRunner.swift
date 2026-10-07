import Foundation

/// Runs scripts with the login shell's PATH: a GUI app only gets /usr/bin:/bin:/usr/sbin:/sbin,
/// so Homebrew tools and the user's own bin folders would be missing.
enum ScriptRunner {
    private static var path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    /// Background scripts stay referenced until they exit.
    private static var running: Set<Process> = []

    /// Asks the login shell for its PATH once, in the background.
    static func loadShellPath() {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-l", "-c", "printf %s \"$PATH\""]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let value = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            guard p.terminationStatus == 0, !value.isEmpty else { return }
            DispatchQueue.main.async { path = value }
        }
    }

    /// Starts `script` without waiting for it. `onExit` runs on the main thread.
    static func launch(_ script: Script, onExit: @escaping (Process) -> Void) -> Process? {
        let p = process(script)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { p in
            DispatchQueue.main.async {
                running.remove(p)
                onExit(p)
            }
        }
        guard (try? p.run()) != nil else { return nil }
        running.insert(p)
        return p
    }

    /// Runs `script` to the end and returns what it printed (stdout and stderr together).
    /// Cancelling the task terminates the script.
    static func output(of script: Script) async -> (text: String, status: Int32) {
        let p = process(script)
        let failure = "Couldn't run \(script.path)"
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    guard (try? p.run()) != nil else {
                        return cont.resume(returning: (failure, -1))
                    }
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    cont.resume(returning: (String(decoding: data, as: UTF8.self), p.terminationStatus))
                }
            }
        } onCancel: {
            if p.isRunning { p.terminate() }
        }
    }

    private static func process(_ script: Script) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: script.path)
        p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        return p
    }
}
