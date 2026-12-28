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
case ["--demo"]:
    // For working on an interface without real data.
    let store = Store(saved: nil)
    store.loadDemo()
    print(try Report.state(of: store).line())
default:
    FileHandle.standardError.write(Data("""
        Usage: prbar --dump | --watch | --demo

          --dump   Print your open PRs, your review queue and the agents working on them, once.
          --watch  Keep running, and print the same as a line of JSON whenever it changes. Write
                   "refresh" to its input to read everything again; it stops when its input closes.
          --demo   Print one such line with made-up PRs and agents.

        """.utf8))
    exit(2)
}

func print(_ line: Data) {
    FileHandle.standardOutput.write(line)
}

func watch() {
    let store = Store()
    let changes = Changes()
    store.onChange = {
        for change in changes.update(store) { try? print(Report.notification(change).line()) }
    }
    store.start()

    // Compared here rather than in the store's change callback, which leaves out errors and refreshes.
    var printed = Data()
    let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
        guard let line = try? Report.state(of: store).line(), line != printed else { return }
        printed = line
        print(line)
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
