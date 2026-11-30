import Foundation
import Darwin

enum ApplicationStartup {
    enum LaunchMode: Equatable {
        case application
        case captureAntigravityQuota
    }

    static func launchMode(for arguments: [String]) throws -> LaunchMode {
        if Array(arguments.dropFirst()) == ["--capture-agy-quota"] {
            return .captureAntigravityQuota
        }
        // AppKit and UserDefaults accept single-dash launch arguments.
        if let option = arguments.dropFirst().first(where: { $0.hasPrefix("--") }) {
            throw StartupError.unsupportedOption(option)
        }
        return .application
    }

    static func validateArguments(_ arguments: [String]) throws {
        _ = try launchMode(for: arguments)
    }

    static func readCaptureInput(
        descriptor: Int32 = STDIN_FILENO,
        maximumBytes: Int = 1_048_576,
        timeout: TimeInterval = 2
    ) throws -> Data {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var input = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw StartupError.captureInput("Timed out reading quota input") }
            var event = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&event, 1, Int32(min(remaining * 1_000, 2_000).rounded(.up)))
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { throw StartupError.captureInput("Unable to read quota input before timeout") }
            guard event.revents & Int16(POLLERR | POLLNVAL) == 0 else {
                throw StartupError.captureInput("Unable to read quota input")
            }
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw StartupError.captureInput("Unable to read quota input") }
            if count == 0 { return input }
            guard input.count + count <= maximumBytes else {
                throw StartupError.captureInput("Quota input exceeds the size limit")
            }
            input.append(contentsOf: buffer.prefix(count))
        }
    }

    enum StartupError: LocalizedError {
        case unsupportedOption(String)
        case lockFailure(String, Int32)
        case captureInput(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedOption(let option):
                return "Unsupported command-line option: \(option)"
            case .lockFailure(let operation, let code):
                return "Cannot \(operation) the application instance lock: \(String(cString: strerror(code)))"
            case .captureInput(let message):
                return message
            }
        }
    }
}

final class ApplicationInstanceLock {
    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    static func acquire(at url: URL? = nil) throws -> ApplicationInstanceLock? {
        let lockURL = try url ?? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("CodexMonitor/instance.lock")
        try FileManager.default.createDirectory(
            at: lockURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        // The descriptor must not survive exec in quota-check subprocesses.
        let descriptor = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            throw ApplicationStartup.StartupError.lockFailure("open", errno)
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            close(descriptor)
            if code == EWOULDBLOCK || code == EAGAIN { return nil }
            throw ApplicationStartup.StartupError.lockFailure("acquire", code)
        }
        return ApplicationInstanceLock(descriptor: descriptor)
    }

    deinit {
        // Keep the inode in place: unlinking it can let new processes lock a
        // different file while an existing instance still owns the old one.
        close(descriptor)
    }
}
