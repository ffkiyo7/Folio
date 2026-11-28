import Foundation
import SwiftUI

/// The executable's entry: `Folio --cli comments …` (the `folio comments` command) answers and exits without
/// starting the app; anything else is the app.
@main
enum FolioMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--cli" {
            exit(runCLI(Array(args.dropFirst())))
        }
        FolioApp.main()
    }

    static func runCLI(_ args: [String]) -> Int32 {
        var output = CommentsCLI.Output()
        let status: Int32
        if args.first == "comments" {
            status = CommentsCLI.run(Array(args.dropFirst()), cwd: URL(fileURLWithPath: FileManager.default.currentDirectoryPath), output: &output)
        } else {
            output.err = "folio: 命令行模式只有 comments 子命令\n\n" + CommentsCLI.usage + "\n"
            status = 2
        }
        FileHandle.standardOutput.write(Data(output.out.utf8))
        FileHandle.standardError.write(Data(output.err.utf8))
        return status
    }
}
