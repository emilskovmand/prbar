import Foundation
import PRBarCore
#if os(Windows)
import CRT
#endif

// The command line version for systems without the menu bar app.
if CommandLine.arguments.dropFirst() == ["--dump"] {
    Store().dump()
} else {
    FileHandle.standardError.write(Data("""
        Usage: prbar --dump

          --dump   Print your open PRs, your review queue and the agents working on them, once.

        """.utf8))
    exit(2)
}
