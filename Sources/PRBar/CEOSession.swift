import Foundation
import PRBarCore

/// One turn of the CEO, in a process of PRBar's own, so it isn't a thread in T3 Code. It reaches T3's thread
/// tools the way any outside app does: after you approve it once in T3 Code.
final class CEOSession {
    enum Event: Equatable {
        /// The provider's id for the chat, when it picks that itself.
        case session(String)
        /// Whether T3's tools answered: "connected", "needs-auth", "failed"…
        case tools(status: String)
        case reply(String)
        case toolCall(id: String, name: String, input: ToolInput)
        case toolResult(id: String, failed: Bool, text: String)
        case failure(String)
        /// The model that wrote an answer.
        case model(String)
        /// The answer is complete; the process takes a moment longer to quit.
        case finished
    }

    enum Problem: Equatable {
        /// T3 Code hasn't let this provider in.
        case needsApproval
        case unreachable
        case other(String)
    }

    struct ToolInput: Decodable, Equatable {
        var threadId: String?
        var title: String?
        var action: String?
        var message: String?
        var requestId: String?
    }

    private let process = Process()
    /// You stopped it; however the command quits then isn't a problem.
    private final class Stopped { var value = false }
    private let stopped = Stopped()

    /// Starts a turn. `onEvent` and `onEnd` are called on the main thread; `onEnd` gets what went wrong, if anything.
    init(_ turn: CEOProvider.Turn, on provider: CEOProvider, model: String, message: String, images: [URL] = [], instructions: String,
         onEvent: @escaping (Event) -> Void, onEnd: @escaping (Problem?) -> Void) throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = try provider.arguments(turn, model: model, instructions: instructions, images: images)
        process.currentDirectoryURL = ceoFolder
        process.environment = ProcessInfo.processInfo.environment.merging(["PATH": Shell.path]) { $1 }

        // From a file rather than a pipe, which would kill PRBar with SIGPIPE if the command quits without reading it.
        let input = FileManager.default.temporaryDirectory.appendingPathComponent("prbar-ceo-\(UUID().uuidString)")
        try provider.input(message: message, images: images).write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        let out = Pipe(), err = Pipe()
        process.standardInput = try FileHandle(forReadingFrom: input)
        process.standardOutput = out
        process.standardError = err
        try process.run()

        let process = process, stopped = stopped
        DispatchQueue.global(qos: .userInitiated).async {
            var errors = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async { errors = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }

            var buffer = Data()
            while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let events = provider.events(in: buffer[..<newline])
                    buffer = Data(buffer[(newline + 1)...])
                    if !events.isEmpty { DispatchQueue.main.async { events.forEach(onEvent) } }
                }
            }
            process.waitUntilExit()
            group.wait()
            let problem = provider.problem(status: process.terminationStatus, killed: process.terminationReason == .uncaughtSignal,
                                           errors: String(decoding: errors, as: UTF8.self))
            DispatchQueue.main.async { onEnd(stopped.value ? nil : problem) }
        }
    }

    func stop() {
        stopped.value = true
        process.terminate()
    }
}
