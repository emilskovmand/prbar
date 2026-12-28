import XCTest
@testable import PRBar

final class UpdaterTests: XCTestCase {
    func testFormulaVersionComesFromItsTagOrVersion() {
        let formula = """
        class Prbar < Formula
          url "https://github.com/emilskovmand/prbar/archive/refs/tags/v0.1.48.tar.gz"
          sha256 "abc"
        """
        XCTAssertEqual(Updater.formulaVersion(in: formula), "0.1.48")
        XCTAssertEqual(Updater.formulaVersion(in: formula + "\n  version \"0.2.0\"\n"), "0.2.0")
        XCTAssertNil(Updater.formulaVersion(in: "class Prbar < Formula\nend"))
    }

    func testNewestTag() {
        let tags = try! JSONSerialization.data(withJSONObject: [["name": "v0.1.9"], ["name": "v0.1.48"], ["name": "latest"]])
        XCTAssertEqual(Updater.newestTag(in: tags), "0.1.48")
    }

    /// A tag pushed before the formula points at it isn't offered to Homebrew installs, so Update
    /// can't restart into the same version and offer it again.
    func testOnlyNewerVersionsAreOffered() {
        XCTAssertEqual(Updater.newer("0.1.49", than: "0.1.48"), "0.1.49")
        XCTAssertNil(Updater.newer("0.1.48", than: "0.1.48"))
        XCTAssertNil(Updater.newer("0.1.48", than: "0.1.48-2-gabc123"))
        XCTAssertNil(Updater.newer(nil, than: "0.1.48"))
        XCTAssertTrue(Version("0.1.10")! > Version("0.1.9")!)
    }
}
