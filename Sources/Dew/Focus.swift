import Foundation

enum Focus {
    enum Failure: Error { case failed }

    // Only used when the user explicitly opts into their own shortcuts.
    static func set(_ active: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", active ? "Dew On" : "Dew Off"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { task in
                if task.terminationStatus == 0 { continuation.resume() }
                else { continuation.resume(throwing: Failure.failed) }
            }
            do {
                try process.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                    if process.isRunning { process.terminate() }
                }
            } catch { continuation.resume(throwing: error) }
        }
    }
}
