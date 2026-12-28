import XCTest
@testable import PRBarCore

final class PathTests: XCTestCase {
    func testWalksUpToTheRootAndStops() {
        #if os(Windows)
        let path = #"C:\Users\me\app"#
        #else
        let path = "/Users/me/app"
        #endif
        XCTAssertEqual(foldersUp(from: URL(fileURLWithPath: path)).map(\.lastPathComponent), ["app", "me", "Users"])
        #if os(Windows)
        let drive = URL(fileURLWithPath: #"C:\"#)
        XCTAssertEqual(foldersUp(from: drive).map(\.path), [], "\(drive.path), \(drive.standardizedFileURL.path)")
        #endif
        XCTAssertTrue(foldersUp(from: URL(fileURLWithPath: "/")).isEmpty)
    }

    func testFoldersFromAntigravityLinks() {
        let agents = AntigravityAgents()
        #if os(Windows)
        XCTAssertEqual(agents.firstFolder(in: #"["file:///c:/Users/me/app"]"#), "c:/Users/me/app")
        XCTAssertEqual(agents.firstFolder(in: #"["file:///c%3A/Users/me/my%20app"]"#), "c:/Users/me/my app")
        #else
        XCTAssertEqual(agents.firstFolder(in: #"["file:///Users/me/my%20app"]"#), "/Users/me/my app")
        #endif
        XCTAssertNil(agents.firstFolder(in: "[]"))
    }

    func testFolderNames() {
        XCTAssertEqual(folderName("/Users/me/bli-1234-sync"), "bli-1234-sync")
        XCTAssertEqual(folderName("/Users/me/app/"), "app")
        XCTAssertEqual(folderName(""), "")
        #if os(Windows)
        XCTAssertEqual(folderName(#"C:\Users\me\bli-1234-sync"#), "bli-1234-sync")
        XCTAssertEqual(folderName("C:/Users/me/app"), "app")
        #endif
    }

    func testShortensPathsInSubagentNames() {
        for path in ["/Users/me/dev/app", "/home/me/dev/app/", "~/dev/app", #"C:\Users\me\dev\app"#, "C:/Users/me/dev/app"] {
            XCTAssertEqual(LocalAgents.shorteningPaths("/code-review \(path)"), "/code-review app", path)
        }
        XCTAssertEqual(LocalAgents.shorteningPaths("/code-review medium"), "/code-review medium")
    }
}
