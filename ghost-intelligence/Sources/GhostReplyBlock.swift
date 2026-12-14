import Foundation

enum GhostReplyBlock: Equatable {
    case prose(String)
    case code(language: String, source: String)

    static func parse(_ message: String) -> [Self] {
        let lines = message.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var result: [Self] = []
        var prose: [String] = []
        var code: [String] = []
        var language = ""
        var opening: String?
        var fenceSize = 0
        for line in lines {
            let text = line.trimmingCharacters(in: .whitespaces)
            let count = text.prefix(while: { $0 == "`" }).count
            if opening != nil {
                if count >= fenceSize && text.dropFirst(count).isEmpty {
                    result.append(.code(language: String(language.prefix(32)), source: code.joined(separator: "\n")))
                    opening = nil
                    code.removeAll(keepingCapacity: true)
                } else {
                    code.append(line)
                }
            } else if count >= 3 && !text.dropFirst(count).contains("`") {
                if !prose.isEmpty {
                    result.append(.prose(prose.joined(separator: "\n")))
                    prose.removeAll(keepingCapacity: true)
                }
                opening = line
                fenceSize = count
                language = String(text.dropFirst(count)).trimmingCharacters(in: .whitespaces)
            } else {
                prose.append(line)
            }
        }
        if let opening {
            // A truncated or partial answer must never lose visible characters.
            result.append(.prose(([opening] + code).joined(separator: "\n")))
        }
        if !prose.isEmpty { result.append(.prose(prose.joined(separator: "\n"))) }
        return result
    }
}
