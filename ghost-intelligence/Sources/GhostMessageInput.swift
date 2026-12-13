import Foundation

enum GhostMessageInput {
    static let historyLimit = 4_000
    static let imageQuestionLimit = 4_000

    static func chatLimit(for model: String) -> Int {
        model == "bonsai-2.5:27b" ? 24_000 : 4_000
    }

    static func lengthIssue(for text: String, limit: Int) -> String? {
        guard text.utf16.count > limit else { return nil }
        return "Shorten this message to fit the \(limit.formatted())-character limit."
    }

    static func chatMessages(history entries: [(role: String, text: String)], latest: String) -> [[String: String]] {
        var messages: [[String: String]] = []
        for entry in entries {
            let content = String(decoding: entry.text.utf16.prefix(historyLimit), as: UTF16.self)
            guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if entry.role == "user" {
                if messages.last?["role"] == "user" { messages.removeLast() }
                messages.append(["role": "user", "content": content])
            } else if messages.last?["role"] == "user" {
                messages.append(["role": "assistant", "content": content])
            }
        }
        if messages.last?["role"] == "user" { messages.removeLast() }
        messages.append(["role": "user", "content": latest])
        return Array(messages.suffix(9))
    }
}
