import Foundation

/// FileHandle.bytes can serialize blocking reads across unrelated pipes.
/// Only read a pipe when it has data, and assemble UTF-8 lines on the consumer.
@MainActor
public func readLogLines(from pipe: Pipe, onLine: (String) -> Void) async {
    let handle = pipe.fileHandleForReading
    let chunks = AsyncStream<Data> { continuation in
        handle.readabilityHandler = { input in
            let data = input.availableData
            if data.isEmpty {
                input.readabilityHandler = nil
                continuation.finish()
            } else {
                continuation.yield(data)
            }
        }
    }
    defer { handle.readabilityHandler = nil }

    var pending = Data()
    for await chunk in chunks {
        guard !Task.isCancelled else { return }
        pending.append(chunk)
        while let end = pending.firstIndex(of: 0x0a) {
            guard !Task.isCancelled else { return }
            onLine(String(decoding: pending[..<end], as: UTF8.self))
            pending.removeSubrange(...end)
        }
    }
    if !pending.isEmpty && !Task.isCancelled {
        onLine(String(decoding: pending, as: UTF8.self))
    }
}
