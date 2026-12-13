import Foundation

@main
struct GhostWorkspacePolicyRegression {
    static func main() {
        typealias Policy = GhostWorkspacePolicy
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ description: String) {
            precondition(condition(), description)
            checks += 1
        }
        func decision(_ address: String, from source: URL? = Policy.home, main: Bool = true,
                      link: Bool = false, download: Bool = false, signingIn: Bool = false) -> Policy.Route {
            Policy.route(URL(string: address), from: source, mainFrame: main, userLink: link,
                         wantsDownload: download, signingIn: signingIn)
        }

        check(decision(Policy.origin + "/", from: nil) == .workspace, "first workspace load")
        check(decision(Policy.origin + "/calculator") == .workspace, "same-origin navigation")
        check(decision(Policy.origin + "/api/chat", main: false) == .workspace, "same-origin frame")
        check(decision(Policy.origin + "/mcp/callback?code=fixture&state=fixture") == .workspace, "OAuth callback")
        check(decision("http://" + Policy.host + ":10008/", link: true) == .blocked, "plain HTTP denied")
        check(decision("https://" + Policy.host + ":10009/", link: true) == .blocked, "wrong port denied")
        check(decision("https://fixture@" + Policy.host + ":10008/", link: true) == .blocked, "userinfo denied")
        check(decision("file:///tmp/test.html", link: true) == .blocked, "file navigation denied")
        check(decision("javascript:alert(1)", link: true) == .blocked, "script URL denied")
        check(decision("https://example.com/article", link: true) == .external, "tapped public reference")
        check(decision("https://example.com/article") == .blocked, "automatic external navigation denied")
        check(decision("https://example.com/article", main: false, link: true) == .blocked, "external iframe denied")
        check(decision("https://example.com/article", from: nil, link: true) == .blocked, "no trusted link source")

        let issuer = "https://" + Policy.host
        var auth = URLComponents(string: issuer + "/realms/msi-vnc/protocol/openid-connect/auth")!
        let query = [
            URLQueryItem(name: "client_id", value: "fixture"),
            URLQueryItem(name: "redirect_uri", value: Policy.origin + "/mcp/callback"),
            URLQueryItem(name: "resource", value: issuer + "/mcp"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: String(repeating: "a", count: 43)),
            URLQueryItem(name: "code_challenge", value: String(repeating: "b", count: 43))
        ]
        auth.queryItems = query
        let start = auth.url!
        let login = issuer + "/realms/msi-vnc/login-actions/authenticate?session_code=fixture"
        check(decision(start.absoluteString) == .signIn, "exact authorization request")
        check(decision(start.absoluteString, from: nil) == .blocked, "uninitiated sign-in denied")
        check(decision(start.absoluteString, main: false) == .blocked, "sign-in subframe denied")
        check(decision(login) == .blocked, "login action before sign-in denied")
        check(decision(login, from: start, signingIn: true) == .signInContinuation, "active sign-in accepts login form")
        check(decision(login, signingIn: true) == .signInContinuation, "redirect before first provider commit")
        check(decision(login, from: nil, signingIn: true) == .signInContinuation, "redirect without a source URL")
        check(decision(issuer + "/realms/other/login-actions/authenticate", from: start, signingIn: true) == .blocked,
              "other realm denied")
        check(decision(issuer + "/admin", from: start, signingIn: true) == .blocked, "provider admin denied")
        auth.queryItems = query + [URLQueryItem(name: "redirect_uri", value: "https://example.com/")]
        check(decision(auth.url!.absoluteString) == .blocked, "duplicate OAuth redirect denied")
        auth.queryItems = query.map {
            $0.name == "redirect_uri" ? URLQueryItem(name: $0.name, value: "https://example.com/") : $0
        }
        check(decision(auth.url!.absoluteString) == .blocked, "wrong OAuth callback denied")

        let blob = "blob:" + Policy.origin + "/fixture"
        check(decision(blob, download: true) == .download, "workspace Blob download")
        check(decision(blob) == .blocked, "Blob is not a browsing target")
        check(decision(blob, main: false, download: true) == .blocked, "iframe download denied")
        check(decision(blob, from: start, download: true) == .blocked, "identity page cannot download workspace data")
        check(decision("blob:https://example.com/fixture", download: true) == .blocked, "foreign Blob denied")
        check(decision("ssh://Administrator@" + Policy.host + ":22", link: true) == .external, "configured SSH link")
        check(decision("vnc://" + Policy.host + ":5900", link: true) == .external, "configured VNC link")
        check(decision("vnc://" + Policy.host + ":5900") == .blocked, "automatic VNC launch denied")
        check(decision("ssh://Administrator@" + Policy.host + ":22?cmd=fixture", link: true) == .blocked,
              "SSH command-bearing link denied")
        check(decision("ssh://Administrator@example.com:22", link: true) == .blocked, "unknown SSH host denied")
        check(Policy.exportFilename("../../Ghost Report.txt") == "Ghost Report.txt", "export stays in its folder")
        check(Policy.exportFilename("..\\..\\") == "Ghost-export.txt", "invalid export name falls back")
        check(Policy.exportFilename("report\n.csv") == "report_.csv", "export name removes control characters")
        print("Ghost Workspace navigation and export checks passed: \(checks)")
    }
}
