import Foundation

// A GUI app only gets /usr/bin:/bin:/usr/sbin:/sbin, so scripts run with the login shell's PATH instead.
enum ScriptRunner {
    private static var path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    private static var running: Set<Process> = []

    static func loadShellPath() {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        DispatchQueue.global(qos: .utility).async {
            let login = Process()
            login.executableURL = URL(fileURLWithPath: shell)
            login.arguments = ["-l", "-c", "printf %s \"$PATH\""]
            let out = Pipe()
            login.standardOutput = out
            login.standardError = FileHandle.nullDevice
            login.standardInput = FileHandle.nullDevice
            guard (try? login.run()) != nil else { return }
            let value = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            login.waitUntilExit()
            guard login.terminationStatus == 0, !value.isEmpty else { return }
            DispatchQueue.main.async { path = value }
        }
    }

    static func launch(_ script: Script, onExit: @escaping (Process) -> Void) -> Process? {
        let child = process(script)
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        child.terminationHandler = { finished in
            DispatchQueue.main.async {
                running.remove(finished)
                onExit(finished)
            }
        }
        guard (try? child.run()) != nil else { return nil }
        running.insert(child)
        return child
    }

    static func output(of script: Script) async -> (text: String, status: Int32) {
        let child = process(script)
        let failure = "Couldn't run \(script.path)"
        let pipe = Pipe()
        child.standardOutput = pipe
        child.standardError = pipe
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    guard (try? child.run()) != nil else {
                        return cont.resume(returning: (failure, -1))
                    }
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    child.waitUntilExit()
                    cont.resume(returning: (String(decoding: data, as: UTF8.self), child.terminationStatus))
                }
            }
        } onCancel: {
            if child.isRunning { child.terminate() }
        }
    }

    private static func process(_ script: Script) -> Process {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: script.path)
        child.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        child.environment = env
        child.standardInput = FileHandle.nullDevice
        return child
    }
}
