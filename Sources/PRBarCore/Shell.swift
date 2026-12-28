import Foundation

package enum Shell {
    #if os(Windows)
    /// The folders programs are looked for in: the PATH, then where the installers put gh and git,
    /// since a PATH they changed only reaches programs started afterwards.
    private static let folders: [String] = {
        // Windows calls it "Path", and its names ignore case.
        let environment = ProcessInfo.processInfo.environment
        let path = environment.first { $0.key.uppercased() == "PATH" }?.value ?? ""
        let programs = environment.first { $0.key.uppercased() == "PROGRAMFILES" }?.value ?? #"C:\Program Files"#
        return path.split(separator: ";").map(String.init) + [programs + #"\GitHub CLI"#, programs + #"\Git\cmd"#]
    }()

    /// The program's full path; Windows has no `env` to look it up.
    private static func find(_ program: String) -> URL? {
        folders.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(program + ".exe") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
    #else
    /// Menu bar and tray apps launch with a minimal PATH, so add the usual tool locations.
    package static let path: String = {
        let home = NSHomeDirectory()
        #if os(macOS)
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        #else
        let extra = ["\(home)/.local/bin", "/usr/local/bin", "/usr/bin", "/bin", "/snap/bin", "/home/linuxbrew/.linuxbrew/bin"]
        #endif
        let inherited = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return (extra + [inherited]).joined(separator: ":")
    }()
    #endif

    package struct Failure: Error, CustomStringConvertible {
        package let description: String
        /// The exit status, or nil when the command didn't finish (timed out, or couldn't start).
        package var status: Int32? = nil

        package init(description: String, status: Int32? = nil) {
            self.description = description
            self.status = status
        }
    }

    package static func run(_ args: [String], cwd: String? = nil, timeout: TimeInterval = 30) throws -> Data {
        let p = Process()
        #if os(Windows)
        guard let program = args.first, let executable = find(program) else {
            // The status `env` gives on the other systems.
            throw Failure(description: "\(args.first ?? ""): No such file or directory", status: 127)
        }
        p.executableURL = executable
        p.arguments = Array(args.dropFirst())
        #else
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        p.environment = env
        #endif
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()

        // Read both pipes before waiting, so a large output on either cannot fill it and deadlock.
        var data = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async { data = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global(qos: .utility).async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        if group.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            throw Failure(description: "\(args.first ?? "") timed out")
        }
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(decoding: errData, as: UTF8.self)
            let firstLine = msg.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").first ?? ""
            throw Failure(description: firstLine.isEmpty ? "exit \(p.terminationStatus)" : firstLine, status: p.terminationStatus)
        }
        return data
    }
}
