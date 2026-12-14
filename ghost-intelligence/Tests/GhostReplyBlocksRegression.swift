import Foundation

@main struct GhostReplyBlocksRegression {
    static func main() {
        let fence = String(repeating: "`", count: 3)
        precondition(GhostReplyBlock.parse("hello") == [.prose("hello")])
        let html = "<script>alert(1)</script>"
        let input = "Example:\r\n" + fence + "html\r\n  " + html + "\r\n" + fence + "\r\nDone"
        precondition(GhostReplyBlock.parse(input) == [.prose("Example:"), .code(language: "html", source: "  " + html), .prose("Done")])
        let truncated = fence + "swift\n  let x = 2"
        precondition(GhostReplyBlock.parse(truncated) == [.prose(truncated)])
        let longFence = fence + "`"
        precondition(GhostReplyBlock.parse(longFence + "text\n" + fence + "\n" + longFence) == [.code(language: "text", source: fence)])
        let multi = fence + "\nx\n" + fence + "\n" + fence + "py\ny\n" + fence
        precondition(GhostReplyBlock.parse(multi) == [.code(language: "", source: "x"), .code(language: "py", source: "y")])
        print("Native code display: 5 regression cases passed")
    }
}
