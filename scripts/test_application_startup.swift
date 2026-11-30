import Foundation
import Darwin

// swiftc Sources/CodexMonitor/Services/ApplicationStartup.swift scripts/test_application_startup.swift -o /tmp/test_application_startup
@main
struct ApplicationStartupTests {
    static func main() throws {
        let arguments = CommandLine.arguments
        if arguments.count == 5, arguments[1] == "--lock-worker" {
            try runWorker(lockPath: arguments[2], resultPath: arguments[3], releasePath: arguments[4])
            return
        }
        if arguments.count == 4, arguments[1] == "--exec-lock-worker" {
            let owner = try ApplicationInstanceLock.acquire(at: URL(fileURLWithPath: arguments[2]))
            precondition(owner != nil)
            let argv = [arguments[0], "--exec-arrived", arguments[3]].map { strdup($0) } + [nil]
            withExtendedLifetime(owner) {
                argv.withUnsafeBufferPointer { buffer in
                    _ = execv(arguments[0], buffer.baseAddress!)
                }
                preconditionFailure("execv failed")
            }
        }
        if arguments.count == 3, arguments[1] == "--exec-arrived" {
            try Data("arrived".utf8).write(to: URL(fileURLWithPath: arguments[2]), options: .atomic)
            Thread.sleep(forTimeInterval: 15)
            return
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexMonitor-startup-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lockURL = directory.appendingPathComponent("instance.lock")

        for arguments in [["app"], ["app", "-psn_0_123"], ["app", "-ApplePersistenceIgnoreState", "YES"]] {
            try ApplicationStartup.validateArguments(arguments)
            let mode = try ApplicationStartup.launchMode(for: arguments)
            precondition(mode == .application)
        }
        let captureMode = try ApplicationStartup.launchMode(for: ["app", "--capture-agy-quota"])
        precondition(captureMode == .captureAntigravityQuota)
        for option in ["--help", "--unknown=value"] {
            do {
                try ApplicationStartup.validateArguments(["app", option])
                preconditionFailure("Unsupported CLI arguments must not start the GUI")
            } catch ApplicationStartup.StartupError.unsupportedOption(let rejected) {
                precondition(rejected == option)
            }
        }
        do {
            _ = try ApplicationStartup.launchMode(for: ["app", "--capture-agy-quota", "unexpected"])
            preconditionFailure("Invalid capture arguments must not fall through to the GUI")
        } catch ApplicationStartup.StartupError.unsupportedOption {}
        try testCaptureInput()

        var owner = try ApplicationInstanceLock.acquire(at: lockURL)
        precondition(owner != nil)
        let contended = try ApplicationInstanceLock.acquire(at: lockURL)
        precondition(contended == nil)
        owner = nil
        precondition(FileManager.default.fileExists(atPath: lockURL.path), "Do not unlink the lock inode")
        let reacquired = try ApplicationInstanceLock.acquire(at: lockURL)
        precondition(reacquired != nil, "Closing an owner must release its lock")
        // Keep this separate lock alive while testing concurrent processes.
        withExtendedLifetime(reacquired) {}

        let contestedURL = directory.appendingPathComponent("contested.lock")
        let releaseURL = directory.appendingPathComponent("release")
        var workers: [(Process, URL)] = []
        defer {
            for (process, _) in workers where process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }
        for index in 0..<20 {
            let resultURL = directory.appendingPathComponent("result-\(index)")
            let process = try worker(lockURL: contestedURL, resultURL: resultURL, releaseURL: releaseURL)
            workers.append((process, resultURL))
        }
        try waitForResults(workers.map(\.1))
        let winners = try workers.filter { try String(contentsOf: $0.1, encoding: .utf8) == "acquired" }
        precondition(winners.count == 1, "Concurrent launches must have exactly one winner")
        try Data().write(to: releaseURL)
        for (process, _) in workers { process.waitUntilExit() }
        precondition(workers.allSatisfy { $0.0.terminationStatus == 0 })
        let afterExit = try ApplicationInstanceLock.acquire(at: contestedURL)
        precondition(afterExit != nil, "Normal process exit must release the lock")

        let killedURL = directory.appendingPathComponent("killed.lock")
        let killedResultURL = directory.appendingPathComponent("killed-result")
        let killedProcess = try worker(
            lockURL: killedURL,
            resultURL: killedResultURL,
            releaseURL: directory.appendingPathComponent("never-release")
        )
        workers.append((killedProcess, killedResultURL))
        try waitForResults([killedResultURL])
        let killedResult = try String(contentsOf: killedResultURL, encoding: .utf8)
        precondition(killedResult == "acquired")
        kill(killedProcess.processIdentifier, SIGKILL)
        killedProcess.waitUntilExit()
        let afterKill = try ApplicationInstanceLock.acquire(at: killedURL)
        precondition(afterKill != nil, "Killed processes must not leave a stale lock")

        let execURL = directory.appendingPathComponent("exec.lock")
        let execResultURL = directory.appendingPathComponent("exec-result")
        let execProcess = Process()
        execProcess.executableURL = URL(fileURLWithPath: arguments[0])
        execProcess.arguments = ["--exec-lock-worker", execURL.path, execResultURL.path]
        try execProcess.run()
        workers.append((execProcess, execResultURL))
        try waitForResults([execResultURL])
        precondition(execProcess.isRunning)
        let afterExec = try ApplicationInstanceLock.acquire(at: execURL)
        precondition(afterExec != nil, "Exec must close the lock descriptor even while the new process remains alive")
        execProcess.terminate()
        execProcess.waitUntilExit()

        let invalidURL = directory.appendingPathComponent("missing/instance.lock")
        try Data().write(to: invalidURL.deletingLastPathComponent())
        do {
            _ = try ApplicationInstanceLock.acquire(at: invalidURL)
            preconditionFailure("Invalid lock paths must fail instead of launching unlocked")
        } catch {}

        let symlinkURL = directory.appendingPathComponent("symlink.lock")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: lockURL)
        do {
            _ = try ApplicationInstanceLock.acquire(at: symlinkURL)
            preconditionFailure("The lock must not follow a symlink")
        } catch ApplicationStartup.StartupError.lockFailure("open", _) {}

        print("ApplicationStartup: capture routing and bounded stdin, argument validation, lock contention, 20 concurrent launches, exit and exec recovery, invalid paths and symlink rejection passed")
    }

    private static func testCaptureInput() throws {
        func readPipe(_ content: String, closeWriter: Bool, limit: Int = 1_048_576) throws -> Data {
            var descriptors = [Int32](repeating: -1, count: 2)
            precondition(pipe(&descriptors) == 0)
            defer {
                close(descriptors[0])
                if !closeWriter { close(descriptors[1]) }
            }
            let bytes = Array(content.utf8)
            bytes.withUnsafeBytes { buffer in
                if !bytes.isEmpty { precondition(write(descriptors[1], buffer.baseAddress, bytes.count) == bytes.count) }
            }
            if closeWriter { close(descriptors[1]) }
            return try ApplicationStartup.readCaptureInput(descriptor: descriptors[0], maximumBytes: limit, timeout: 0.05)
        }
        let payload = try readPipe("{\"quota\":{}}", closeWriter: true)
        precondition(String(decoding: payload, as: UTF8.self) == "{\"quota\":{}}")
        do {
            _ = try readPipe("", closeWriter: false)
            preconditionFailure("An idle stdin must time out instead of leaving a helper running")
        } catch ApplicationStartup.StartupError.captureInput {}
        do {
            _ = try readPipe(String(repeating: "x", count: 32), closeWriter: true, limit: 16)
            preconditionFailure("Oversized stdin must be rejected")
        } catch ApplicationStartup.StartupError.captureInput {}
    }

    private static func worker(lockURL: URL, resultURL: URL, releaseURL: URL) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--lock-worker", lockURL.path, resultURL.path, releaseURL.path]
        try process.run()
        return process
    }

    private static func runWorker(lockPath: String, resultPath: String, releasePath: String) throws {
        let owner = try ApplicationInstanceLock.acquire(at: URL(fileURLWithPath: lockPath))
        try Data((owner == nil ? "contended" : "acquired").utf8).write(
            to: URL(fileURLWithPath: resultPath), options: .atomic
        )
        guard let owner else { return }
        withExtendedLifetime(owner) {
            let deadline = Date().addingTimeInterval(15)
            while !FileManager.default.fileExists(atPath: releasePath), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }

    private static func waitForResults(_ urls: [URL]) throws {
        let deadline = Date().addingTimeInterval(10)
        while !urls.allSatisfy({ url in
            guard let result = try? String(contentsOf: url, encoding: .utf8) else { return false }
            return ["acquired", "contended", "arrived"].contains(result)
        }) {
            precondition(Date() < deadline, "Timed out waiting for lock workers")
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}
