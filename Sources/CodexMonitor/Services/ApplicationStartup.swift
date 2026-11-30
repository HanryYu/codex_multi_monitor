import Foundation
import Darwin

enum ApplicationStartup {
    static func validateArguments(_ arguments: [String]) throws {
        // AppKit and UserDefaults accept single-dash launch arguments. This app
        // has no CLI modes; never turn an unsupported command into a GUI launch.
        if let option = arguments.dropFirst().first(where: { $0.hasPrefix("--") }) {
            throw StartupError.unsupportedOption(option)
        }
    }

    enum StartupError: LocalizedError {
        case unsupportedOption(String)
        case lockFailure(String, Int32)

        var errorDescription: String? {
            switch self {
            case .unsupportedOption(let option):
                return "Unsupported command-line option: \(option)"
            case .lockFailure(let operation, let code):
                return "Cannot \(operation) the application instance lock: \(String(cString: strerror(code)))"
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
