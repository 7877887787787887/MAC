import Foundation

@main enum GhostMessageInputRegression {
    static func main() {
        let bonsai = "bonsai-2.5:27b"
        let qwenBoundary = "  " + String(repeating: "🧰", count: 1_998) + "\n "
        precondition(qwenBoundary.utf16.count == 4_000)
        for model in ["auto", "qwen3.5:9b", "qwen3.5:4b"] {
            let limit = GhostMessageInput.chatLimit(for: model)
            precondition(limit == 4_000)
            precondition(GhostMessageInput.lengthIssue(for: qwenBoundary, limit: limit) == nil)
            precondition(GhostMessageInput.lengthIssue(for: qwenBoundary + "!", limit: limit) != nil)
        }

        let bonsaiLimit = GhostMessageInput.chatLimit(for: bonsai)
        let longPrompt = qwenBoundary + String(repeating: "x", count: 19_997) + " ! "
        precondition(bonsaiLimit == 24_000 && longPrompt.utf16.count == 24_000)
        precondition(GhostMessageInput.lengthIssue(for: longPrompt, limit: bonsaiLimit) == nil)
        precondition(GhostMessageInput.lengthIssue(for: longPrompt + "!", limit: bonsaiLimit) != nil)
        precondition(GhostMessageInput.lengthIssue(for: qwenBoundary, limit: GhostMessageInput.imageQuestionLimit) == nil)
        precondition(GhostMessageInput.lengthIssue(for: qwenBoundary + "!", limit: GhostMessageInput.imageQuestionLimit) != nil)

        let history = (0..<6).flatMap { turn in
            [(role: "user", text: "request \(turn)"),
             (role: "assistant", text: String(repeating: "x", count: 4_001))]
        } + [(role: "user", text: String(repeating: " ", count: 4_000) + "!"),
             (role: "user", text: "abandoned turn")]
        let messages = GhostMessageInput.chatMessages(history: history, latest: longPrompt)
        precondition(messages.count == 9)
        precondition(messages.first?["content"] == "request 2")
        precondition(messages.map { $0["role"] } == ["user", "assistant", "user", "assistant", "user", "assistant", "user", "assistant", "user"])
        precondition(messages.dropLast().allSatisfy { ($0["content"] ?? "").utf16.count <= 4_000 })
        precondition(messages.last?["content"] == longPrompt)
        precondition(GhostMessageInput.chatMessages(history: [], latest: qwenBoundary) == [["role": "user", "content": qwenBoundary]])
        print("Native message input checks passed.")
    }
}
