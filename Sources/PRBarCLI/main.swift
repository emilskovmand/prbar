import Foundation
import PRBarCore
#if os(Windows)
import CRT
#endif

// The command line version for systems without the menu bar app.
switch Array(CommandLine.arguments.dropFirst()) {
case ["--dump"]:
    Store().dump()
case ["--watch"]:
    watch()
default:
    FileHandle.standardError.write(Data("""
        Usage: prbar --dump | --watch

          --dump   Print your open PRs, your review queue and the agents working on them, once.
          --watch  Keep running, and print the same as a line of JSON whenever it changes. Write
                   "refresh" to its input to read everything again; it stops when its input closes.

        """.utf8))
    exit(2)
}

func watch() {
    let store = Store()
    store.start()

    // Compared here rather than on the store's own change callback, which leaves out errors and refreshes.
    var printed = Data()
    let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
        guard let json = try? Snapshot(store).json(), json != printed else { return }
        printed = json
        FileHandle.standardOutput.write(json + Data("\n".utf8))
    }
    RunLoop.main.add(timer, forMode: .common)

    // The app that started this closes the input when it quits, also through WSL.
    Thread.detachNewThread {
        while let line = readLine() {
            if line == "refresh" { DispatchQueue.main.async { store.refreshAll() } }
        }
        exit(0)
    }
    RunLoop.main.run()
}
