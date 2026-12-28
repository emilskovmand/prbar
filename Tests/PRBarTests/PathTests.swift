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
        XCTAssertTrue(foldersUp(from: URL(fileURLWithPath: #"C:\"#)).isEmpty)
        #endif
        XCTAssertTrue(foldersUp(from: URL(fileURLWithPath: "/")).isEmpty)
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
