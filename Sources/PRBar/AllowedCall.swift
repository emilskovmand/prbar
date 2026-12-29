import Foundation

/// The one tool call a turn may make, with exactly these arguments. The provider asks before it makes a call,
/// so an answer that was changed on the way, or meant for another thread, never leaves this Mac.
struct AllowedCall {
    static let flag = "--allow-call"

    private let file: URL
    /// Fails closed: whatever goes wrong with the check, such as PRBar being replaced by an update, exits with 2,
    /// which is what blocks a call.
    let command: String

    init(tool: String, arguments: [String: Any]) throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("prbar-call-\(UUID().uuidString).json")
        let data = try JSONSerialization.data(withJSONObject: ["tool": tool, "arguments": arguments])
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        func quoted(_ text: String) -> String { "'\(text.replacingOccurrences(of: "'", with: "'\\''"))'" }
        command = "\(quoted(Bundle.main.executablePath ?? "")) \(Self.flag) \(quoted(file.path)) || exit 2"
    }

    /// The provider asked before it made the call. When it didn't, nothing kept the call from being another one.
    var wasChecked: Bool { !FileManager.default.fileExists(atPath: file.path) }

    /// Nothing is allowed from here on.
    func end() { try? FileManager.default.removeItem(at: file) }

    /// 0 when `input`, what the provider says about the call it's about to make, is the call in `file`. That
    /// uses it up, so the same answer can't be sent twice.
    static func check(_ input: Data, against file: URL) -> Int32 {
        func refuse(_ reason: String) -> Int32 {
            FileHandle.standardError.write(Data("PRBar didn't allow this call: \(reason)\n".utf8))
            return 2
        }
        guard let data = try? Data(contentsOf: file), let allowed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tool = allowed["tool"] as? String, let arguments = allowed["arguments"] as? [String: Any] else {
            return refuse("the answer has been sent already.")
        }
        guard let call = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              (call["tool_name"] as? String)?.components(separatedBy: "__").last == tool else { return refuse("only \(tool) may be used.") }
        guard let given = call["tool_input"] as? [String: Any], NSDictionary(dictionary: given).isEqual(to: arguments) else {
            return refuse("the arguments aren't exactly the ones you were given. Call it again with exactly those.")
        }
        // Whoever takes the file away is the one that may go on.
        return unlink(file.path) == 0 ? 0 : refuse("the answer has been sent already.")
    }
}
