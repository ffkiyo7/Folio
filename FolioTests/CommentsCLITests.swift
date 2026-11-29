import XCTest
@testable import Folio

/// `folio comments`, through its entry function (docs/editing-spec.md §5.2): no process is started.
@MainActor
final class CommentsCLITests: XCTestCase {
    let folder = TempFolder()

    private func run(_ args: String...) -> (Int32, CommentsCLI.Output) {
        var output = CommentsCLI.Output()
        let status = CommentsCLI.run(args, cwd: folder.url, environment: [:], output: &output)
        return (status, output)
    }

    private let plan = "para\r\n\r\n<!-- kani #a3f9 open\r\n> 增长了 38%\r\n@ruru 2026-11-26 14:02: 这个数字是哪个口径？\r\n-->\r\n\r\nx\r\n\r\n<!-- kani: 这里要改 -->\r\n"

    func testListAFolder() throws {
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("docs"), withIntermediateDirectories: true)
        _ = folder.write("docs/plan.md", plan)
        _ = folder.write("docs/done.md", "y\n\n<!-- kani #zz00 done\n@codex: 好了\n-->\n")
        _ = folder.write("notes.txt", "<!-- kani: not markdown -->\n")
        _ = folder.write("broken.md", "a\n\n<!-- kani #b1b1 open\n@x: never closed\n")

        let (status, output) = run("list")
        XCTAssertEqual(status, 0)
        XCTAssertEqual(output.out, """
        docs/plan.md:3 #a3f9 open “增长了 38%” ruru: 这个数字是哪个口径？
        docs/plan.md:10 #~10 open 未知: 这里要改

        """)
        XCTAssertEqual(output.err, "broken.md:3 评论块没有结束（缺少 -->）\n")

        let (_, all) = run("list", "docs", "--all", "--json")
        let rows = try? JSONSerialization.jsonObject(with: Data(all.out.utf8)) as? [[String: Any]]
        XCTAssertEqual(rows?.map { $0["id"] as? String }, ["zz00", "a3f9", "~10"])
    }

    func testReplyAndResolveKeepTheFile() throws {
        let url = folder.write("plan.md", plan)
        XCTAssertEqual(run("reply", "plan.md", "#a3f9", "口径一致 --> 见脚注", "--as", "codex").0, 0)
        XCTAssertEqual(run("resolve", "plan.md", "~10", "改好了", "--as", "codex").0, 0)

        let written = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(written.contains("\r\n"), "line breaks as the file had them")
        let threads = KaniFormat.parse(TextFormat.normalize(written)).threads
        XCTAssertEqual(threads.count, 2)
        XCTAssertEqual(threads[0].messages.last?.author, "codex")
        XCTAssertEqual(threads[0].messages.last?.text, "口径一致 --> 见脚注")
        XCTAssertEqual(threads[1].status, .done)
        XCTAssertFalse(threads[1].short, "rewritten in full")
        XCTAssertEqual(threads[1].messages.map(\.text), ["这里要改", "改好了"])
    }

    func testBlocksWithoutAnIdAreTakenByTheirListedLine() throws {
        let url = folder.write("f.md", "a\n\n<!-- kani\n@claude: 没有头\n-->\n\nb\n\n<!-- kani: 短 -->\n")
        XCTAssertEqual(run("list", "f.md").1.out, "f.md:3 #~3 open claude: 没有头\nf.md:9 #~9 open 未知: 短\n")
        XCTAssertEqual(run("reply", "f.md", "~3", "x").0, 0)
        let threads = KaniFormat.parse(try String(contentsOf: url, encoding: .utf8)).threads
        XCTAssertEqual(threads[0].messages.map(\.text), ["没有头", "x"])
        XCTAssertEqual(threads[1].messages.map(\.text), ["短"])
        // The same "~3" again: that block has an id now, and the other one is far away.
        XCTAssertEqual(run("reply", "f.md", "~3", "x").0, 1)
        XCTAssertEqual(KaniFormat.parse(try String(contentsOf: url, encoding: .utf8)).threads[1].messages.count, 1)
    }

    func testMistakes() {
        _ = folder.write("plan.md", plan)
        XCTAssertEqual(run("reply", "plan.md", "nope", "hi").0, 1)
        XCTAssertEqual(run("reply", "missing.md", "a3f9", "hi").0, 1)
        XCTAssertEqual(run("reply", "plan.md", "a3f9").0, 2)
        XCTAssertEqual(run("list", "--everything").0, 2)
        XCTAssertEqual(run("frobnicate").0, 2)
        XCTAssertEqual(run().0, 2)
    }
}
