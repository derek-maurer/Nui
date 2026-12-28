import Foundation
import NuiCore
import OSLog

/// Diagnostic logging for read-aloud/streaming speech. Logs to the unified log
/// and, in debug builds, to `NuiDiagnostics/dictation-speech.log` in the App
/// Group and Application Support containers for on-device inspection.
enum VoiceDiagnostics {
    nonisolated static func log(_ message: String) {
        let logger = Logger(subsystem: "com.morphdev.nui", category: "dictation-speech")
        logger.info("\(message, privacy: .public)")
        #if DEBUG
        let line = "[\(Date().timeIntervalSince1970)] \(message)\n"
        let data = Data(line.utf8)
        var directories: [URL] = []
        if let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: NuiAppGroup.identifier
        ) {
            directories.append(group.appendingPathComponent("NuiDiagnostics", isDirectory: true))
        }
        if let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            directories.append(
                support
                    .appendingPathComponent("Nui", isDirectory: true)
                    .appendingPathComponent("NuiDiagnostics", isDirectory: true)
            )
        }
        for directory in directories {
            try? FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let file = directory.appendingPathComponent("dictation-speech.log")
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: file, options: .atomic)
            }
        }
        #endif
    }
}
