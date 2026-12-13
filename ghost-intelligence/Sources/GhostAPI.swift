import Foundation

struct GhostHealth: Decodable {
    let ready: Bool
    let model: String
    let modelReady: Bool?
    let warming: Bool?
    let otherModelLoaded: Bool?
    let modelIssue: String?
}
struct GhostProject: Decodable, Identifiable {
    let id: String
    let label: String
}
struct GhostDiscoveredProject: Decodable, Identifiable {
    let name: String
    let path: String
    var id: String { path }
}
struct GhostProjectScan: Decodable {
    let projects: [GhostDiscoveredProject]
    let limited: Bool
    let unreadable: Int
}
struct GhostTarget: Decodable {
    let label: String
    let address: String
    let vnc: String?
}
struct GhostMCP: Decodable {
    let configured: Bool?
    let connected: Bool?
    let directSSH: Bool?
    let desktop: Bool?
}
struct GhostOptions: Decodable {
    let projects: [GhostProject]
    let targets: [String: GhostTarget]
    let mcp: GhostMCP
}
struct GhostConnector: Decodable, Identifiable {
    let id: String
    let name: String
    let endpoint: String
    struct Tool: Decodable { let name: String; let description: String? }
    let tools: [Tool]
}
struct GhostConnectors: Decodable {
    let connectors: [GhostConnector]
    let msi: GhostMCP
}
struct GhostAction: Codable, Identifiable {
    let id = UUID()
    let name: String
    let ok: Bool
    let approvalOnly: Bool?
    let command: String?
    let attemptedCommand: String?
    let browserPreviewId: String?
    let output: String?
    let durationMs: Int?
    let check: String?
    enum CodingKeys: String, CodingKey { case name,ok,approvalOnly,command,attemptedCommand,browserPreviewId,output,durationMs,check }
}
struct GhostUsage: Codable {
    let inputTokens: Int?
    let generatedTokens: Int?
    let decodeMs: Int?
    let passes: Int?
    var rate: String {
        guard let n=generatedTokens, let ms=decodeMs, ms>0 else { return "--" }
        return String(format:"%.1f", Double(n)*1000/Double(ms))
    }
}
struct GhostApproval: Codable, Identifiable {
    let id: String
    let kind: String?
    let target: String
    let command: String
    let reason: String
    let expires: Double?
}
struct GhostResult: Codable {
    let reply: String
    let actions: [GhostAction]?
    let approval: GhostApproval?
    let taskWorkspace: String?
    let usage: GhostUsage?
    let model: String?
    let elapsedMs: Int?
    let truncated: Bool?
}
struct GhostForegroundReceipt: Decodable {
    let state: String
    let result: GhostResult?
    let failure: GhostReplyFailure?
}
struct GhostReplyFailure: Decodable {
    let code: String
    let error: String

    static func restoresDraft(for code: String?) -> Bool {
        guard let code else { return false }
        return ["model_memory_pressure", "model_status_unavailable", "model_wait_interrupted",
                "model_progress_timeout", "bonsai_context_limit"].contains(code)
    }
}
struct GhostReceipt: Codable {
    let ok: Bool
    let executed: Bool?
    let uncertain: Bool?
    let exitCode: Int?
    let output: String?
    let stderr: String?
    let truncated: Bool?
    let continuation: GhostResult?
    let continuationError: String?
}
struct GhostJob: Decodable {
    let id: String
    let task: Int
    let state: String
    let prompt: String?
    var status: String?
    var draft: String?
    let result: GhostResult?
    let error: String?
    let code: String?
    var actions: [GhostAction]?
}
struct GhostJobFeedEvent: Decodable {
    struct Update: Decodable {
        let append: String?
        let draft: String?
        let status: String?
        let actions: [GhostAction]?
    }
    let job: GhostJob?
    let update: Update?
}
struct GhostJobSummary: Decodable, Identifiable {
    let id:String
    let task:Int
    let state:String
    let startedAt:Double
    let prompt:String
    let status:String?
}
struct GhostJobIndex: Decodable {
    let journalReady:Bool
    let journalWarnings:Int
    let jobs:[GhostJobSummary]
}
struct GhostError: LocalizedError {
    let message: String
    let code: String?
    let confirmed: Bool
    let httpStatus: Int?
    var errorDescription: String? { message }
    init(message: String, code: String? = nil, confirmed: Bool = false, httpStatus: Int? = nil) {
        self.message = message
        self.code = code
        self.confirmed = confirmed
        self.httpStatus = httpStatus
    }
}
private final class GhostNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
@MainActor final class GhostAPI {
    static let origin = GhostWorkspacePolicy.origin
    private let delegate = GhostNoRedirect()
    private lazy var session: URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=100
        config.timeoutIntervalForResource=1900
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies=false
        return URLSession(configuration:config,delegate:delegate,delegateQueue:nil)
    }()
    private func request(_ route: String, body: [String:Any]? = nil) throws -> URLRequest {
        guard route.hasPrefix("/api/"), let url=URL(string:Self.origin+route),
              url.scheme=="https", url.host=="msi.tail28f016.ts.net", url.port==10008 else {
            throw GhostError(message:"Invalid private MSI API address.")
        }
        var r=URLRequest(url:url)
        if route.hasPrefix("/api/health") || route == "/api/options" || route == "/api/model/warm" ||
            route.hasPrefix("/api/chat/receipt?") { r.timeoutInterval = 7 }
        if route.hasPrefix("/api/jobs/live?") { r.timeoutInterval = 22 }
        r.setValue("application/json",forHTTPHeaderField:"Accept")
        if let body {
            r.httpMethod="POST"
            r.setValue(Self.origin,forHTTPHeaderField:"Origin")
            r.setValue("application/json",forHTTPHeaderField:"Content-Type")
            r.httpBody=try JSONSerialization.data(withJSONObject:body)
        }
        return r
    }
    func data(_ route:String, body:[String:Any]?=nil) async throws -> Data {
        let (data,response)=try await session.data(for:request(route,body:body))
        try check(response,data:data)
        return data
    }
    func get<T:Decodable>(_ type:T.Type,_ route:String,body:[String:Any]?=nil) async throws -> T {
        try JSONDecoder().decode(type,from:try await data(route,body:body))
    }
    func foregroundReceipt(_ requestID: UUID) async throws -> GhostForegroundReceipt {
        try await get(GhostForegroundReceipt.self, "/api/chat/receipt?id=" + requestID.uuidString.lowercased())
    }
    private func errorObject(_ data: Data) -> [String: Any]? {
        func decode(_ packet: Data) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: packet)) as? [String: Any]
        }
        if let object = decode(data) { return object }
        return data.split(separator: 0x0a).lazy.compactMap { decode(Data($0)) }.first {
            $0["error"] is String || $0["code"] is String
        }
    }
    private func check(_ response:URLResponse,data:Data?=nil) throws {
        guard let http=response as? HTTPURLResponse else { throw GhostError(message:"No HTTP response.") }
        if !(200..<300).contains(http.statusCode) {
            var detail="HTTP \(http.statusCode)"
            let object = data.flatMap { errorObject($0) }
            if let message = object?["error"] as? String { detail = message }
            if http.statusCode==403 { detail += " Connect to the authorized Tailscale account." }
            let code = object?["code"] as? String
            let hasErrorMessage = object?["error"] is String
            let typedError = hasErrorMessage && code?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let needsErrorBody = http.statusCode==408 || http.statusCode==409
            let confirmed = typedError || ((400..<500).contains(http.statusCode) && (!needsErrorBody || hasErrorMessage))
            throw GhostError(message:detail, code:code, confirmed:confirmed, httpStatus:http.statusCode)
        }
    }
    func stream(_ route:String, body:[String:Any]?=nil, event:(String,[String:Any],Data)throws->Void) async throws {
        var r=try request(route,body:body)
        r.setValue("application/x-ndjson",forHTTPHeaderField:"Accept")
        let (bytes,response)=try await session.bytes(for:r)
        var errorData: Data?
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var body = Data()
            var lineStart = 0
            do {
                for try await byte in bytes.prefix(16 * 1024) {
                    body.append(byte)
                    if byte == 0x0a {
                        let line = Data(body.dropFirst(lineStart))
                        lineStart = body.count
                        if let object = errorObject(line), object["error"] is String || object["code"] is String { break }
                    }
                }
            } catch {
                // Retain the observed HTTP status if the error body was interrupted.
                try Task.checkCancellation()
            }
            errorData = body
        }
        try check(response,data:errorData)
        var finished=false
        var delta=""
        var lastPaint=Date.distantPast
        func paint()throws{
            guard !delta.isEmpty else{return}
            try event("delta",["type":"delta","content":delta],Data())
            delta="";lastPaint=Date()
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard !line.isEmpty, let data=line.data(using:.utf8),
                  let packet=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                  let type=packet["type"] as? String else { continue }
            if type=="delta" {
                delta += packet["content"] as? String ?? ""
                if Date().timeIntervalSince(lastPaint)>=0.034 || delta.utf16.count>=512 {try paint()}
                continue
            }
            try paint()
            if type=="error" { throw GhostError(message:packet["error"] as? String ?? "Task failed.", code:packet["code"] as? String, confirmed:true) }
            try event(type,packet,data)
            if type=="done" { finished=true; break }
        }
        try paint()
        if !finished { throw GhostError(message:"Connection ended before a final receipt. Inspect MSI before retrying.") }
    }
}

