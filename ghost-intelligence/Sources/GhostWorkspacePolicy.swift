import Foundation

enum GhostWorkspacePolicy {
    static let host = "msi.tail28f016.ts.net"
    static let origin = "https://" + host + ":10008"
    static let home = URL(string: origin + "/")!
    private static let issuer = "https://" + host
    private static let realm = "/realms/msi-vnc"
    private static let signInPath = realm + "/protocol/openid-connect/auth"

    enum Route: Equatable {
        case workspace, signIn, signInContinuation, download, external, blocked
    }

    static func isWorkspace(_ url: URL?) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return parts.scheme?.lowercased() == "https" && parts.host?.lowercased() == host &&
            parts.port == 10008 && parts.user == nil && parts.password == nil
    }

    static func isDownload(_ url: URL?) -> Bool {
        guard let url else { return false }
        if isWorkspace(url) { return true }
        guard url.scheme?.lowercased() == "blob" else { return false }
        return isWorkspace(URL(string: String(url.absoluteString.dropFirst(5))))
    }

    private static func isIdentityProvider(_ parts: URLComponents) -> Bool {
        parts.scheme?.lowercased() == "https" && parts.host?.lowercased() == host &&
            (parts.port == nil || parts.port == 443) && parts.user == nil && parts.password == nil &&
            parts.fragment == nil
    }

    private static func validSignIn(_ parts: URLComponents) -> Bool {
        guard parts.percentEncodedPath == signInPath, let items = parts.queryItems else { return false }
        func value(_ key: String) -> String? {
            let matches = items.filter { $0.name == key }
            return matches.count == 1 ? matches.first?.value : nil
        }
        func validChallenge(_ challenge: String?) -> Bool {
            challenge?.range(of: "^[a-zA-Z0-9_-]{43}$", options: .regularExpression) != nil
        }
        return value("redirect_uri") == origin + "/mcp/callback" &&
            value("resource") == issuer + "/mcp" && value("response_type") == "code" &&
            value("code_challenge_method") == "S256" && validChallenge(value("state")) &&
            validChallenge(value("code_challenge"))
    }

    private static func identityContinuation(_ parts: URLComponents) -> Bool {
        let paths = ["authenticate", "required-action", "restart", "reset-credentials"]
        return parts.percentEncodedPath == signInPath ||
            paths.contains { parts.percentEncodedPath == realm + "/login-actions/" + $0 }
    }

    static func isIdentityPage(_ url: URL?) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return isIdentityProvider(parts) && identityContinuation(parts)
    }

    static func route(_ url: URL?, from source: URL?, mainFrame: Bool, userLink: Bool,
                      wantsDownload: Bool, signingIn: Bool) -> Route {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .blocked }
        if wantsDownload { return mainFrame && isWorkspace(source) && isDownload(url) ? .download : .blocked }
        if isWorkspace(url) { return .workspace }
        guard mainFrame else { return .blocked }

        if isIdentityProvider(parts) {
            if isWorkspace(source) && validSignIn(parts) { return .signIn }
            if signingIn && (source == nil || isWorkspace(source) || isIdentityPage(source)) &&
                identityContinuation(parts) { return .signInContinuation }
            return .blocked
        }

        guard userLink && isWorkspace(source), let scheme = parts.scheme?.lowercased(),
              let target = parts.host?.lowercased() else { return .blocked }
        if scheme == "https" && target != host && parts.user == nil && parts.password == nil {
            return .external
        }
        guard parts.password == nil, parts.path.isEmpty || parts.path == "/",
              parts.query == nil, parts.fragment == nil else { return .blocked }
        switch scheme {
        case "vnc":
            return target == host && parts.port == 5900 && parts.user == nil ? .external : .blocked
        case "ssh":
            let knownHost = target == host || target == "desktop-29ut26t-1.tail28f016.ts.net"
            return knownHost && parts.port == 22 && parts.user == "Administrator" ? .external : .blocked
        default:
            return .blocked
        }
    }

    static func exportFilename(_ suggested: String) -> String {
        let leaf = suggested.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? ""
        let sanitized = String(leaf.prefix(96)).replacingOccurrences(
            of: "[^a-zA-Z0-9 ._-]", with: "_", options: .regularExpression
        )
        let name = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return name.isEmpty ? "Ghost-export.txt" : name
    }
}
