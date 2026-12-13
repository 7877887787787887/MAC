import Foundation

struct GhostArchive: Codable, Identifiable {
    var id = UUID()
    var title: String
    var date = Date()
    var entries: [GhostEntry]
    var project: String
    var path: String
    var draft: String
}
struct GhostLocalSnapshot: Codable {
    var version = 1
    var threads: [[GhostEntry]]
    var archives: [GhostArchive]
    var drafts: [String]
    var projects: [String]
    var paths: [String]
    var lane: Int
}
enum GhostLocalStorage {
    private static let disk=DispatchQueue(label:"ghost.local.archive",qos:.userInitiated)
    static func loadAsync() async throws -> (GhostLocalSnapshot?,Int) {
        try await withCheckedThrowingContinuation { continuation in
            disk.async {
                do {
                    let snapshot=try load()
                    let bytes=(try? FileManager.default.attributesOfItem(atPath:url().path)[.size] as? Int) ?? 0
                    continuation.resume(returning:(snapshot,bytes))
                }catch{continuation.resume(throwing:error)}
            }
        }
    }
    static func saveAsync(_ snapshot:GhostLocalSnapshot,completion:@escaping (Result<Int,Error>)->Void) {
        disk.async {
            do{completion(.success(try save(snapshot)))}
            catch{completion(.failure(error))}
        }
    }
    static func flush(_ snapshot:GhostLocalSnapshot) throws -> Int {
        try disk.sync {try save(snapshot)}
    }
    static func url() throws -> URL {
        let base = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        var dir = base.appendingPathComponent("GhostPrivate",isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var values=URLResourceValues();values.isExcludedFromBackup=true
        try dir.setResourceValues(values)
        return dir.appendingPathComponent("conversations-v1.json")
    }
    static func load() throws -> GhostLocalSnapshot? {
        let file=try url()
        guard FileManager.default.fileExists(atPath:file.path) else {return nil}
        let value=try JSONDecoder().decode(GhostLocalSnapshot.self,from:Data(contentsOf:file))
        guard value.version==1,value.threads.count==2,value.drafts.count==2,value.projects.count==2,value.paths.count==2,(0...1).contains(value.lane) else {throw GhostError(message:"Unsupported local conversation format. Original file preserved.")}
        return value
    }
    private static func save(_ value:GhostLocalSnapshot) throws -> Int {
        let data=try JSONEncoder().encode(value)
        guard data.count <= 25*1024*1024 else {throw GhostError(message:"Local archive exceeds 25 MB. Export or remove saved conversations manually.")}
        try data.write(to:url(),options:[.atomic,.completeFileProtection])
        return data.count
    }
}

