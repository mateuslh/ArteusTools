import Foundation
import OSLog

enum TokenUsageDiagnostics {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "ArteusTools",
        category: "TokenUsage"
    )
    private static let lock = NSLock()

    static let logURL: URL = {
        let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/ArteusTools", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("token-usage.log")
    }()

    static func log(_ message: String) {
        logger.info("\(message, privacy: .public)")
        guard let data = "\(Date().ISO8601Format()) \(message)\n".data(using: .utf8) else { return }

        lock.lock()
        defer { lock.unlock() }
        do {
            if !FileManager.default.fileExists(atPath: logURL.path) {
                try Data().write(to: logURL)
            }
            let handle = try FileHandle(forWritingTo: logURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            logger.error("Falha ao gravar diagnóstico: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func elapsed(since start: ContinuousClock.Instant) -> String {
        let value = start.duration(to: .now).components
        return String(format: "%.3fs", Double(value.seconds) + Double(value.attoseconds) / 1e18)
    }
}
