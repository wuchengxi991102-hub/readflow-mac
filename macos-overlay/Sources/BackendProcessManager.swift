import Darwin
import Foundation

final class BackendProcessManager {
    private var process: Process?
    private var logHandle: FileHandle?
    private(set) var port: Int = 18765

    let backendRoot: String

    init() {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "ReadFlowBackendRoot") as? String,
           !configured.isEmpty
        {
            self.backendRoot = configured
        } else {
            self.backendRoot = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/ReadFlow")
        }
    }

    private var cacheDir: URL {
        let dir = URL(fileURLWithPath: backendRoot).appendingPathComponent(".cache")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var pidFileURL: URL { cacheDir.appendingPathComponent("backend.pid") }
    private var logFileURL: URL { cacheDir.appendingPathComponent("backend.log") }

    @discardableResult
    func startBackend() -> Int {
        stopStaleBackendFromPidFile()

        let chosenPort = BackendProcessManager.findFreePort(startingAt: 18765, count: 20)
        self.port = chosenPort

        // Execute python directly with `-m uvicorn` so spaces in "Application Support" never break #! shebangs.
        let pythonPath = "\(backendRoot)/.venv/bin/python"
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else {
            return chosenPort
        }

        FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
        let fh = try? FileHandle(forWritingTo: logFileURL)
        self.logHandle = fh

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [
            "-m", "uvicorn",
            "backend.main:app",
            "--host", "127.0.0.1",
            "--port", "\(chosenPort)",
            "--log-level", "warning",
        ]
        proc.currentDirectoryURL = URL(fileURLWithPath: backendRoot)

        var env = ProcessInfo.processInfo.environment
        env["PYTHONPATH"] = backendRoot
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:/usr/bin:/bin"
        proc.environment = env

        if let fh {
            proc.standardOutput = fh
            proc.standardError = fh
        } else {
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
        }

        do {
            try proc.run()
            self.process = proc
            try? "\(proc.processIdentifier)".write(to: pidFileURL, atomically: true, encoding: .utf8)
        } catch {
            // Leave process nil; UI will display backend unreachable message.
        }

        return chosenPort
    }

    func stopBackend() {
        if let proc = process, proc.isRunning {
            proc.terminate()
            let deadline = Date().addingTimeInterval(1.5)
            while proc.isRunning && Date() < deadline {
                usleep(30_000)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        process = nil
        try? logHandle?.close()
        logHandle = nil
        try? FileManager.default.removeItem(at: pidFileURL)
    }

    private func stopStaleBackendFromPidFile() {
        guard let text = try? String(contentsOf: pidFileURL, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1
        else { return }

        guard kill(pid, 0) == 0 else {
            try? FileManager.default.removeItem(at: pidFileURL)
            return
        }

        // Verify PID truly belongs to readflow-mac before terminating!
        let check = Process()
        let outPipe = Pipe()
        check.executableURL = URL(fileURLWithPath: "/bin/ps")
        check.arguments = ["-p", "\(pid)", "-o", "command="]
        check.standardOutput = outPipe
        check.standardError = Pipe()
        if (try? check.run()) != nil {
            check.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            let cmd = String(data: data, encoding: .utf8) ?? ""
            if cmd.lowercased().contains("readflow") && cmd.contains("uvicorn") {
                kill(pid, SIGTERM)
                usleep(200_000)
            }
        }
        try? FileManager.default.removeItem(at: pidFileURL)
    }

    static func findFreePort(startingAt start: Int, count: Int) -> Int {
        for offset in 0..<count {
            let candidate = start + offset
            if isPortAvailable(UInt16(candidate)) {
                return candidate
            }
        }
        return start
    }

    private static func isPortAvailable(_ port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }
}
