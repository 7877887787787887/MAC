import Foundation
import SwiftUI

struct GhostForegroundRequest: Codable, Equatable {
    let id: UUID
    let userEntry: UUID
    let restoresDraft: Bool
    let originalDraft: String?
}

struct GhostDetachedSubmission: Codable {
    let userEntry: UUID
    let originalDraft: String?
}

struct GhostEntry: Codable, Identifiable {
    var id = UUID()
    let role: String
    var text: String
    var streaming = false
    var result: GhostResult?
    var approval: GhostApproval?
    var receipt: GhostReceipt?
    var detachedID: String?
    var detachedSubmission: GhostDetachedSubmission?
    var foregroundRequest: GhostForegroundRequest?
    var excludedFromContext: Bool?
    var activity: [String] = []
}

@MainActor final class GhostStore: ObservableObject {
    private enum ReplyRecoveryAttempt: Equatable { case attempted, paused }
    private static let bonsaiModel = "bonsai-2.5:27b"
    private static let qwen9B = "qwen3.5:9b"
    private let api=GhostAPI()
    private let defaults=UserDefaults.standard
    @Published var threads: [[GhostEntry]] = [[], []]
    @Published var archives: [GhostArchive] = []
    @Published var storageWarning: String?
    @Published var storageBytes = 0
    private var drafts = ["", ""]
    private var projects = ["none", "none"]
    private var paths = ["", ""]
    private var storageLoaded = false
    @Published private(set) var storageRestoring=true
    private var starting=false
    private var refreshing=false
    private var saveRevision=0
    @Published var prewarmOnLaunch=true { didSet {defaults.set(prewarmOnLaunch,forKey:"native.prewarm")} }
    @Published var performanceProfile="adaptive" { didSet {defaults.set(performanceProfile,forKey:"native.performanceProfile")} }
    private var saving: Task<Void,Never>?
    @Published var lane = 0
    @Published var draft = "" { didSet { scheduleSave() } }
    @Published private var exclusiveBusy = false
    @Published private var runningLanes: Set<Int> = []
    @Published var status = "Connecting to MSI..."
    @Published var health: GhostHealth?
    @Published private var modelStatusUnavailable = false
    @Published var error: String?
    @Published var options: GhostOptions?
    @Published var projectScan: GhostProjectScan?
    @Published var projectScanStatus = ""
    @Published private(set) var scanningProjects = false
    @Published var connectors: [GhostConnector] = []
    @Published var remoteStatus: GhostMCP?
    @Published var remoteResult = ""
    @Published var remoteImage: Data?
    @Published var settingsBusy = false
    @Published var settingsFeedback = ""
    @Published private var jobIDs: [String:String] = [:]
    @Published var modelChoice = "qwen3.5:9b" { didSet { defaults.set(modelChoice,forKey:"native.model") } }
    @Published var style = "balanced" { didSet { defaults.set(style,forKey:"native.style") } }
    @Published var chatOnly = false { didSet { defaults.set(chatOnly,forKey:"native.chatOnly") } }
    @Published var autoTools = true { didSet { defaults.set(autoTools,forKey:"native.autoTools") } }
    @Published var background = false { didSet { defaults.set(background,forKey:"native.background") } }
    @Published var personal = "" { didSet { defaults.set(personal,forKey:"native.personal") } }
    @Published var voiceRate = 1.0 { didSet { defaults.set(voiceRate,forKey:"native.voiceRate") } }
    @Published var project = "none" { didSet { scheduleSave() } }
    @Published var customPath = "" { didSet { scheduleSave() } }
    private var operation: Task<Void,Never>?
    private var laneOperations: [Int: Task<Void,Never>] = [:]
    private var preparingDetached: Set<Int> = []
    private var laneStatuses: [String?] = [nil, nil]
    private var laneErrors: [String?] = [nil, nil]
    private var attemptedRecovery: Set<Int> = []
    private var replyRecoveryAttempts: [UUID:ReplyRecoveryAttempt] = [:]
    @Published private var recoveringReplyLanes: Set<Int> = []
    var entries: [GhostEntry] { threads[lane] }
    var jobID: String? { jobIDs[String(lane)] }
    var hasPendingReply: Bool { pendingReplyEntry(in: lane) != nil }
    var isRecoveringReply: Bool { recoveringReplyLanes.contains(lane) }
    var busy: Bool { exclusiveBusy || runningLanes.contains(lane) }
    var hasRunningTask: Bool { exclusiveBusy || !runningLanes.isEmpty }
    var canSwitchLane: Bool { !storageRestoring && !exclusiveBusy }
    var hasPendingApproval: Bool { entries.contains { $0.approval != nil } }
    var msiReachable: Bool { health?.ready == true || modelStatusUnavailable }
    private var canSubmitChat: Bool { health?.ready == true || (modelStatusUnavailable && requestedModel == Self.qwen9B) }
    var messageLimit: Int { GhostMessageInput.chatLimit(for:requestedModel) }
    var draftLengthIssue: String? { GhostMessageInput.lengthIssue(for:draft,limit:messageLimit) }
    var canSend: Bool { canBranch && canSubmitChat && !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && draftLengthIssue == nil }
    init() {
        modelChoice=defaults.string(forKey:"native.model") ?? "qwen3.5:9b"
        style=defaults.string(forKey:"native.style") ?? "balanced"
        chatOnly=defaults.bool(forKey:"native.chatOnly")
        autoTools=defaults.object(forKey:"native.autoTools") as? Bool ?? true
        background=defaults.bool(forKey:"native.background")
        personal=defaults.string(forKey:"native.personal") ?? ""
        voiceRate=defaults.object(forKey:"native.voiceRate") as? Double ?? 1.0
        if let saved=defaults.dictionary(forKey:"native.jobIDs") as? [String:String] {
            jobIDs=saved
        } else if let saved=defaults.string(forKey:"native.jobID") {
            lane=min(1,max(0,defaults.integer(forKey:"native.jobLane")))
            jobIDs[String(lane)]=saved
            defaults.set(jobIDs,forKey:"native.jobIDs")
        }
        prewarmOnLaunch=defaults.object(forKey:"native.prewarm") as? Bool ?? true
        performanceProfile=defaults.string(forKey:"native.performanceProfile") ?? "adaptive"
    }
    private func loadLocal() async {
        defer{storageRestoring=false}
        do {
            let (snapshot,bytes)=try await GhostLocalStorage.loadAsync()
            if let saved=snapshot {
                threads=saved.threads;archives=saved.archives;drafts=saved.drafts;projects=saved.projects;paths=saved.paths
                lane=saved.lane
                for l in 0...1 {
                    for i in threads[l].indices {
                        var awaitsReply=false
                        if let request=threads[l][i].foregroundRequest {
                            awaitsReply=threads[l][i].role=="assistant" && threads[l][i].result==nil && threads[l][..<i].contains {
                                $0.id==request.userEntry && $0.role=="user"
                            }
                            if !awaitsReply { threads[l][i].foregroundRequest=nil }
                        }
                        if awaitsReply { threads[l][i].streaming=false }
                        else if threads[l][i].streaming && jobIDs[String(l)] == nil {
                            threads[l][i].streaming=false
                            threads[l][i].text += "\n\nPrevious execution interrupted. Inspect MSI before retrying."
                        }
                        if threads[l][i].approval != nil {
                            threads[l][i].approval=nil
                            threads[l][i].text += "\n\nPrevious approval was not restored. No command is authorized by this history."
                        }
                    }
                }
                draft=drafts[lane];project=projects[lane];customPath=paths[lane]
                storageBytes=bytes
            }
            storageLoaded=true
        }catch{storageWarning="Local history could not be opened. Existing file preserved: "+error.localizedDescription}
    }
    private func captureLane() {
        drafts[lane]=draft;projects[lane]=project;paths[lane]=customPath
    }
    private func localSnapshot() -> GhostLocalSnapshot {
        captureLane()
        return GhostLocalSnapshot(threads:threads,archives:archives,drafts:drafts,projects:projects,paths:paths,lane:lane)
    }
    func scheduleSave() {
        guard storageLoaded else{return}
        saving?.cancel()
        saving=Task{ [weak self] in
            try? await Task.sleep(nanoseconds:400_000_000)
            guard !Task.isCancelled else{return}
            self?.persist()
        }
    }
    func persist(flush:Bool=false) {
        guard storageLoaded else{return}
        let snapshot=localSnapshot()
        saveRevision += 1
        let revision=saveRevision
        if flush{
            do{storageBytes=try GhostLocalStorage.flush(snapshot);storageWarning=nil}
            catch{storageWarning="Local save failed: "+error.localizedDescription}
            return
        }
        GhostLocalStorage.saveAsync(snapshot){[weak self] result in
            Task{@MainActor in
                guard let self,self.saveRevision==revision else{return}
                switch result{
                case .success(let size):self.storageBytes=size;self.storageWarning=nil
                case .failure(let error):self.storageWarning="Local save failed: "+error.localizedDescription
                }
            }
        }
    }
    private func persistBeforeChatSend() async throws {
        guard storageLoaded else { throw GhostError(message:"Protected local conversation storage is unavailable.") }
        let snapshot=localSnapshot()
        saveRevision += 1
        let revision=saveRevision
        do {
            let size: Int=try await withCheckedThrowingContinuation { continuation in
                GhostLocalStorage.saveAsync(snapshot) { continuation.resume(with:$0) }
            }
            if saveRevision==revision { storageBytes=size;storageWarning=nil }
        } catch {
            if saveRevision==revision { storageWarning="Local save failed: "+error.localizedDescription }
            throw error
        }
    }
    func applyPerformanceProfile(_ value:String){
        guard canBranch else{return}
        performanceProfile=value
        switch value {
        case "fast":modelChoice="qwen3.5:4b";style="concise"
        case "quality":modelChoice="qwen3.5:9b";style="detailed"
        default:modelChoice="auto";style="balanced"
        }
    }
    private func archiveCurrent() {
        guard !entries.isEmpty || !draft.isEmpty else{return}
        let title=String((entries.first(where:{$0.role=="user"})?.text ?? draft).prefix(70))
        archives.insert(GhostArchive(title:title.isEmpty ? "Untitled conversation":title,entries:entries,project:project,path:customPath,draft:draft),at:0)
    }
    func openArchive(_ id:UUID) {
        guard canBranch,let i=archives.firstIndex(where:{$0.id==id}) else{return}
        let selected=archives.remove(at:i)
        archiveCurrent()
        threads[lane]=selected.entries.map { var e=$0;e.streaming=false;e.approval=nil;return e }
        draft=selected.draft;project=selected.project;customPath=selected.path
        showTaskError(nil, in: lane); laneStatuses[lane]=nil; status=connectionStatus; persist()
    }
    func removeArchive(_ id:UUID) {
        archives.removeAll{$0.id==id};persist()
    }
    func exportText(_ entries:[GhostEntry])->String {
        entries.map{entry in
            let outputs=(entry.result?.actions ?? []).filter{$0.approvalOnly != true}.map{a in "\n"+a.name+": "+(a.command ?? "")+"\n"+(a.output ?? "")}.joined(separator:"\n")
            return (entry.role=="user" ? "You":"Ghost")+":\n"+entry.text+outputs
        }.joined(separator:"\n\n")
    }
    func start() async {
        guard !starting else{return}
        starting=true;defer{starting=false}
        async let connection:Void=refresh()
        if storageRestoring{await loadLocal()}
        await connection
        recoverIfReady()
        if prewarmOnLaunch && !threads.indices.contains(where:{pendingReplyEntry(in:$0) != nil}) {
            await refresh(warm: true)
        }
    }
    private var requestedModel: String {
        ["qwen3.5:9b", "qwen3.5:4b", "auto", Self.bonsaiModel].contains(modelChoice) ? modelChoice : "qwen3.5:9b"
    }
    private func recoverIfReady(){
        guard !storageRestoring, !exclusiveBusy else { return }
        for index in threads.indices where !runningLanes.contains(index) {
            if jobIDs[String(index)] != nil {
                if msiReachable && attemptedRecovery.insert(index).inserted { resumeJob(in:index) }
            } else if let request=pendingReplyEntry(in:index)?.foregroundRequest,
                      replyRecoveryAttempts[request.id]==nil {
                recoverReply(in:index)
            }
        }
    }
    func refresh(warm:Bool=false) async {
        guard !refreshing else{return}
        refreshing=true;defer{refreshing=false}
        do {
            let choice = requestedModel
            let bonsaiAllowed = chatOnly && project == "none" && !background
            if warm && !hasRunningTask && jobIDs.isEmpty && !threads.indices.contains(where:{pendingReplyEntry(in:$0) != nil}) &&
                choice != "auto" && (choice != Self.bonsaiModel || bonsaiAllowed) {
                _ = try? await api.data("/api/model/warm", body: ["model": choice,"chatOnly": chatOnly])
            }
            let mode = (chatOnly ? "&chatOnly=1" : "") + (project == "none" ? "" : "&workspace=1") + (background ? "&background=1" : "")
            let h=try await api.get(GhostHealth.self,"/api/health?model="+choice+mode)
            if h.ready && health?.ready != true { replyRecoveryAttempts=replyRecoveryAttempts.filter{$0.value == .paused} }
            health=h
            modelStatusUnavailable=false
            recoverIfReady()
            if !busy { if h.ready { self.error=laneErrors[lane] }; status=connectionStatus }
        } catch {
            health=nil
            let failure=error as? GhostError
            modelStatusUnavailable=failure?.confirmed == true && failure?.code == "local_model_unavailable"
            if modelStatusUnavailable { recoverIfReady() }
            if !busy {
                status=connectionStatus
                self.error=modelStatusUnavailable ? laneErrors[lane] : error.localizedDescription
            }
        }
    }
    private var connectionStatus: String {
        if modelStatusUnavailable { return "MSI connected · Ollama unavailable" }
        guard let health, health.ready else { return "Connection unavailable" }
        if let issue=health.modelIssue { return issue }
        if health.modelReady == true { return "GPU ready" }
        return health.warming == true ? "Loading model…" : "MSI connected"
    }
    func isRunning(in taskLane: Int) -> Bool {
        runningLanes.contains(taskLane) || (exclusiveBusy && lane == taskLane)
    }
    private func showTaskStatus(_ label: String, in taskLane: Int) {
        laneStatuses[taskLane] = label
        if lane == taskLane { status = label }
    }
    private func showTaskError(_ message: String?, in taskLane: Int) {
        laneErrors[taskLane] = message
        if lane == taskLane { error = message }
    }
    func switchLane(_ value:Int) {
        guard canSwitchLane, threads.indices.contains(value), value != lane else { return }
        captureLane(); lane=value; error=laneErrors[value]; status=laneStatuses[value] ?? connectionStatus
        project=projects[value];customPath=paths[value];draft=drafts[value];persist()
    }
    func newChat() {
        guard canBranch else { return }
        archiveCurrent();threads[lane]=[]; draft=""; showTaskError(nil, in: lane); laneStatuses[lane]=nil
        status=connectionStatus; project="none"; customPath="";persist()
    }
    private func clip(_ text:String,_ limit:Int=4000)->String {
        String(decoding:text.utf16.prefix(limit),as:UTF16.self)
    }
    private func update(_ lane:Int,_ id:UUID,_ change:(inout GhostEntry)->Void) {
        guard let i=threads[lane].firstIndex(where:{$0.id==id}) else { return }
        change(&threads[lane][i])
    }
    private func appendActivity(_ text:String,_ lane:Int,_ id:UUID) {
        update(lane,id) {
            if $0.activity.last != text { $0.activity.append(text) }
            if $0.activity.count>30 { $0.activity.removeFirst() }
        }
    }
    private func apply(_ result:GhostResult,_ lane:Int,_ id:UUID) {
        update(lane,id) { $0.text=result.reply; $0.result=result; $0.approval=result.approval; $0.streaming=false; $0.foregroundRequest=nil; $0.detachedSubmission=nil }
        if let path=result.taskWorkspace {
            projects[lane] = "custom"; paths[lane] = path
            if self.lane == lane { project = "custom"; customPath = path }
        }
        persist()
    }
    func analyzeImage(_ data:Data,question:String,title:String) -> Bool {
        guard !hasRunningTask,canBranch,health?.ready==true,
              !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              GhostMessageInput.lengthIssue(for:question,limit:GhostMessageInput.imageQuestionLimit) == nil else{return false}
        let l=lane
        let user=GhostEntry(role:"user",text:"[Image: "+String(title.prefix(120))+"]\n"+question)
        let answer=GhostEntry(role:"assistant",text:"",streaming:true)
        threads[l].append(user);threads[l].append(answer)
        exclusiveBusy=true;error=nil;status="Analyzing image on MSI GPU...";persist()
        operation=Task {
            do {
                let result=try await api.get(GhostResult.self,"/api/vision",body:["image":data.base64EncodedString(),"prompt":question])
                try Task.checkCancellation()
                apply(result,l,answer.id)
                status="Image analysis finished"
            }catch{
                self.error=Task.isCancelled ? "Image analysis stopped." : error.localizedDescription
                update(l,answer.id){$0.streaming=false;$0.text=self.error ?? "Image analysis failed."}
                status="Image analysis interrupted"
            }
            exclusiveBusy=false;operation=nil;persist()
        }
        return true
    }
    var canBranch:Bool { !storageRestoring && !busy && jobID==nil && !hasPendingReply && !hasPendingApproval }
    func editMessage(_ id:UUID) {
        guard canBranch,let index=entries.firstIndex(where:{$0.id==id}),entries[index].role=="user" else{return}
        let original=entries[index].text
        archiveCurrent()
        threads[lane]=Array(entries.prefix(index))
        draft=original;error=nil;persist()
    }
    func regenerateText(_ id:UUID) {
        guard canBranch,health?.ready==true,let index=entries.firstIndex(where:{$0.id==id}),entries[index].role=="assistant",!entries[index].streaming else{return}
        let original=entries[index]
        let question=entries.prefix(index).last(where:{$0.role=="user"})?.text ?? ""
        let evidence=(original.result?.actions ?? []).filter{$0.approvalOnly != true}.map{($0.ok ? "Completed: ":"Failed: ")+$0.name+"\n"+($0.output ?? "")}.joined(separator:"\n")
        let prompt="Revise this earlier answer as text only. Do not run or claim to have run any new tools. Use the existing evidence, preserve uncertainty, and correct errors.\nQuestion: "+clip(question,800)+"\nPrevious answer: "+clip(original.text,1500)+"\nExisting evidence: "+clip(evidence,1300)
        archiveCurrent()
        threads[lane]=Array(entries.prefix(index+1))
        send(overridePrompt:prompt,textOnly:true)
    }
    @discardableResult func send(overridePrompt:String?=nil,textOnly:Bool=false) -> Bool {
        guard canBranch,canSubmitChat else{return false}
        let l=lane, prompt=overridePrompt ?? draft
        guard !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return false}
        let selectedModel = requestedModel
        if let issue=GhostMessageInput.lengthIssue(for:prompt,limit:GhostMessageInput.chatLimit(for:selectedModel)) {
            showTaskError(issue,in:l)
            return false
        }
        let history = GhostMessageInput.chatMessages(
            history:threads[l].filter{!$0.streaming && $0.excludedFromContext != true}.map{(role:$0.role,text:$0.text)},
            latest:prompt
        )
        let originalDraft = overridePrompt == nil ? draft : nil
        let detachedID=background && !textOnly ? UUID().uuidString.lowercased() : nil
        let detached=detachedID != nil
        let submitted = GhostEntry(role:"user",text:prompt)
        let foreground=detached ? nil : GhostForegroundRequest(id:UUID(),userEntry:submitted.id,restoresDraft:originalDraft != nil,originalDraft:originalDraft)
        let detachedSubmission=detached ? GhostDetachedSubmission(userEntry:submitted.id,originalDraft:originalDraft) : nil
        threads[l].append(submitted)
        let answer=GhostEntry(role:"assistant",text:"",streaming:true,detachedID:detachedID,detachedSubmission:detachedSubmission,foregroundRequest:foreground)
        threads[l].append(answer)
        if overridePrompt == nil { draft = "" }
        runningLanes.insert(l)
        showTaskError(nil, in: l); showTaskStatus("Starting task…", in: l)
        let chatMode = textOnly || chatOnly
        var body:[String:Any]=["task":l,"project":project,"customPath":customPath,"messages":history,"style":style,"autoTools":textOnly ? false:autoTools,"chatOnly":chatMode,"stream":!detached,"background":detached,"model":selectedModel,"waitForModel":selectedModel == Self.qwen9B,"personalInstructions":clip(personal,1000)]
        if let id=detachedID {
            body["submissionId"]=id
            preparingDetached.insert(l)
            remember(id,lane:l)
        } else if let request=foreground {
            body["requestId"]=request.id.uuidString.lowercased()
        }
        let task = Task<Void,Never> {
            var submissionStarted=false
            defer{ finishLane(l) }
            do {
                try await persistBeforeChatSend()
                try Task.checkCancellation()
                preparingDetached.remove(l)
                submissionStarted=true
                if let id=detachedID {
                    let job=try await api.get(GhostJob.self,"/api/chat",body:body)
                    try await follow(id,l,answer.id,initial:job)
                } else if let request=foreground {
                    try await api.stream("/api/chat",body:body) { type,packet,data in
                        switch type {
                        case "delta": self.update(l,answer.id){$0.text += packet["content"] as? String ?? ""}
                        case "tool": self.update(l,answer.id){$0.text=""}; self.showTaskStatus(packet["content"] as? String ?? "Using tools…", in: l)
                        case "status": self.showTaskStatus(packet["content"] as? String ?? "Working…", in: l)
                        case "trace":
                            if let phase=packet["phase"] as? String,
                               ["intent","tool_start","retry","review","memory_wait","memory_ready","model_status_wait","model_status_ready"].contains(phase),
                               let label=(packet["activity"] as? String ?? packet["label"] as? String) {
                                self.showTaskStatus(label, in: l); self.appendActivity(label,l,answer.id)
                            }
                        case "action": self.appendActivity((packet["ok"] as? Bool == true ? "Completed: ":"Failed: ")+(packet["name"] as? String ?? "tool"),l,answer.id)
                        case "done":
                            let result=try JSONDecoder().decode(GhostResult.self,from:data)
                            guard !result.reply.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                                throw GhostError(message:"MSI returned an empty final answer.")
                            }
                            self.replyRecoveryAttempts.removeValue(forKey:request.id)
                            self.apply(result,l,answer.id)
                        default: break
                        }
                    }
                    showTaskStatus("Task finished",in:l)
                }
            } catch {
                if let request=foreground {
                    await handleForegroundError(error,request:request,started:submissionStarted,lane:l,answer:answer.id)
                    return
                }
                let interrupted=Task.isCancelled
                let failure=error as? GhostError
                let code=failure?.code
                let rejected=detached && (!submissionStarted || ["submission_rejected","task_id_conflict"].contains(code ?? "") ||
                    (failure?.confirmed == true && failure?.httpStatus == 413))
                let mayBeRunning=detached && !rejected && jobIDs[String(l)] != nil
                let message = mayBeRunning ? "Detached task may still be running. Reconnect before submitting again. " + error.localizedDescription : (interrupted ? "Task stopped." : error.localizedDescription)
                showTaskError(message, in: l)
                if code == "bonsai_context_limit" || rejected {
                    if let originalDraft,!restoreDraftIfEmpty(originalDraft,in:l) {
                        retainFailedTurn(in:l,user:submitted.id,answer:answer.id,draft:originalDraft,message:message)
                    } else {
                        threads[l].removeAll { $0.id == submitted.id || $0.id == answer.id }
                    }
                    let label = !submissionStarted ? "Message kept as draft" : rejected ? "Task rejected by MSI" : "Message needs editing"
                    showTaskStatus(label, in: l)
                    if rejected {
                        persist(flush:true)
                        if storageLoaded, storageWarning==nil { remember(nil,lane:l) }
                    }
                } else {
                    update(l,answer.id){ $0.streaming=false; if $0.text.isEmpty { $0.text=message } }
                    showTaskStatus(interrupted ? "Stopped" : "Execution interrupted", in: l)
                }
            }
        }
        laneOperations[l] = task
        return true
    }
    private func finishLane(_ target:Int) {
        preparingDetached.remove(target)
        runningLanes.remove(target)
        recoveringReplyLanes.remove(target)
        laneOperations.removeValue(forKey:target)
        persist()
    }
    private func pendingReplyEntry(in target:Int) -> GhostEntry? {
        threads[target].last { $0.role=="assistant" && $0.foregroundRequest != nil }
    }
    private func matchesForeground(_ request:GhostForegroundRequest,answer:UUID,in target:Int) -> Bool {
        guard let entry=pendingReplyEntry(in:target) else { return false }
        return entry.id==answer && entry.foregroundRequest==request
    }
    @discardableResult private func restoreDraftIfEmpty(_ text:String,in target:Int) -> Bool {
        if target==lane {
            guard draft.isEmpty else { return false }
            draft=text
        } else {
            guard drafts[target].isEmpty else { return false }
            drafts[target]=text
        }
        return true
    }
    private func retainFailedTurn(in target:Int,user:UUID,answer:UUID,draft:String?,message:String,partial:String?=nil) {
        update(target,user){
            if let draft { $0.text=draft }
            $0.excludedFromContext=true
        }
        update(target,answer){
            $0.text=partial.map{$0+"\n\n"+message} ?? message
            $0.streaming=false;$0.foregroundRequest=nil;$0.detachedSubmission=nil;$0.excludedFromContext=true
        }
    }
    private func endForeground(_ request:GhostForegroundRequest,in target:Int,answer:UUID,
                               message:String,label:String,restoreDraft:Bool,removeEntries:Bool=false,
                               preservePartial:Bool=false) {
        guard let pending=pendingReplyEntry(in:target),pending.id==answer,pending.foregroundRequest==request else { return }
        let submitted=threads[target].first(where:{$0.role=="user" && $0.id==request.userEntry})
        let original=restoreDraft && request.restoresDraft ? request.originalDraft ?? submitted?.text : nil
        let placed=original.map{restoreDraftIfEmpty($0,in:target)} ?? false
        let partial=preservePartial && !pending.text.isEmpty ? pending.text : nil
        if removeEntries && (partial != nil || (original != nil && !placed)) {
            retainFailedTurn(in:target,user:request.userEntry,answer:answer,draft:original,message:message,partial:partial)
        } else if removeEntries {
            threads[target].removeAll { $0.id==request.userEntry || $0.id==answer }
        } else {
            update(target,answer) {
                $0.foregroundRequest=nil;$0.streaming=false
                if $0.text.isEmpty { $0.text=message }
            }
        }
        replyRecoveryAttempts.removeValue(forKey:request.id)
        showTaskError(message,in:target)
        showTaskStatus(label,in:target)
    }
    private func handleForegroundError(_ error:Error,request:GhostForegroundRequest,started:Bool,lane target:Int,answer:UUID) async {
        if Task.isCancelled {
            if started && matchesForeground(request,answer:answer,in:target) {
                replyRecoveryAttempts[request.id] = .paused
                update(target,answer){$0.streaming=false}
                showTaskError("Task stopped. Recover the saved reply to check what MSI recorded.",in:target)
                showTaskStatus("Recover reply",in:target)
            } else {
                endForeground(request,in:target,answer:answer,message:"Task stopped.",label:"Stopped",restoreDraft:true,removeEntries:true)
            }
            return
        }
        if !started {
            endForeground(request,in:target,answer:answer,message:"Ghost could not save the local recovery reference. "+error.localizedDescription,
                          label:"Message kept as draft",restoreDraft:true,removeEntries:true)
            return
        }
        if let failure=error as? GhostError,failure.confirmed,failure.code != "reply_already_accepted" {
            let rejected=failure.httpStatus.map{(400..<500).contains($0)}==true ||
                GhostReplyFailure.restoresDraft(for:failure.code) || failure.code=="reply_receipt_capacity"
            endForeground(request,in:target,answer:answer,message:failure.message,
                          label:rejected ? "Message needs attention" : "Execution interrupted",restoreDraft:rejected,removeEntries:rejected,
                          preservePartial:failure.code=="model_progress_timeout")
            return
        }
        await recoverForeground(request,in:target,answer:answer)
    }
    func recoverReply() { recoverReply(in:lane) }
    private func recoverReply(in target:Int) {
        guard !storageRestoring,!exclusiveBusy,!runningLanes.contains(target),jobIDs[String(target)]==nil,
              let entry=pendingReplyEntry(in:target),let request=entry.foregroundRequest else { return }
        runningLanes.insert(target)
        recoveringReplyLanes.insert(target)
        laneOperations[target]=Task {
            defer{ finishLane(target) }
            await recoverForeground(request,in:target,answer:entry.id)
        }
    }
    private func recoverForeground(_ request:GhostForegroundRequest,in target:Int,answer:UUID) async {
        replyRecoveryAttempts[request.id] = .attempted
        recoveringReplyLanes.insert(target)
        showTaskStatus("Checking for the saved MSI reply…",in:target)
        showTaskError(nil,in:target)
        do {
            for attempt in 0..<4 {
                try Task.checkCancellation()
                let receipt=try await api.foregroundReceipt(request.id)
                try Task.checkCancellation()
                guard matchesForeground(request,answer:answer,in:target) else { return }
                switch receipt.state {
                case "completed":
                    guard let result=receipt.result,!result.reply.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                        throw GhostError(message:"MSI returned an incomplete saved reply.")
                    }
                    replyRecoveryAttempts.removeValue(forKey:request.id)
                    apply(result,target,answer)
                    showTaskStatus(result.approval==nil ? "Reply recovered" : "Review required",in:target)
                    return
                case "interrupted":
                    if let failure=receipt.failure,GhostReplyFailure.restoresDraft(for:failure.code),
                       !failure.error.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        endForeground(request,in:target,answer:answer,message:failure.error,
                                      label:"Request interrupted",restoreDraft:true,removeEntries:true,
                                      preservePartial:failure.code=="model_progress_timeout")
                    } else {
                        endForeground(request,in:target,answer:answer,message:"MSI marked this request interrupted. Check completed work before sending again.",
                                      label:"Request interrupted",restoreDraft:true)
                    }
                    return
                case "running":
                    if attempt<3 { try await Task.sleep(nanoseconds:350_000_000) }
                default:
                    throw GhostError(message:"MSI returned an unknown reply state.")
                }
            }
            showTaskError("MSI is still working. Use Recover reply to check again.",in:target)
        } catch {
            guard matchesForeground(request,answer:answer,in:target) else { return }
            if Task.isCancelled {
                replyRecoveryAttempts[request.id] = .paused
                showTaskError("Reply lookup was canceled. Your recoverable request is still saved here.",in:target)
            } else if let failure=error as? GhostError,failure.httpStatus==404,failure.code=="reply_not_retained" {
                endForeground(request,in:target,answer:answer,message:"MSI has no saved reply for this request. Check completed work before sending again.",
                              label:"Reply unavailable",restoreDraft:true)
                return
            } else {
                showTaskError("Could not retrieve the reply. "+error.localizedDescription,in:target)
            }
        }
        update(target,answer){$0.streaming=false}
        showTaskStatus("Recover reply",in:target)
    }
    func forgetPendingReply() {
        guard !busy,let entry=pendingReplyEntry(in:lane),let request=entry.foregroundRequest else { return }
        endForeground(request,in:lane,answer:entry.id,message:"Local reply reference cleared. Check MSI before repeating any work.",
                      label:connectionStatus,restoreDraft:true)
        persist()
    }
    private func remember(_ id:String?,lane:Int) {
        jobIDs[String(lane)]=id
        defaults.set(jobIDs,forKey:"native.jobIDs")
    }
    private func validate(_ job:GhostJob,id:String,lane:Int) throws {
        guard job.id==id, job.task==lane else {
            throw GhostError(message:"MSI returned a receipt for a different task.")
        }
    }
    private func restoreDetachedFailure(_ job:GhostJob,answer:UUID) -> Bool {
        let target=job.task
        guard job.state=="failed",job.result==nil,(job.actions ?? []).isEmpty,
              GhostReplyFailure.restoresDraft(for:job.code),
              let entry=threads[target].first(where:{$0.id==answer && $0.role=="assistant" && $0.detachedID==job.id}) else { return false }
        let failedReply=job.draft ?? entry.text
        let partial=job.code=="model_progress_timeout" && !failedReply.isEmpty ? failedReply : nil
        let message=job.error ?? "Task ended without a confirmed result."
        guard let submission=entry.detachedSubmission else {
            // Older saved jobs do not have a stable link to their user turn.
            if let prompt=job.prompt,!prompt.isEmpty { restoreDraftIfEmpty(prompt,in:target) }
            update(target,answer){
                $0.text=partial.map{$0+"\n\n"+message} ?? message
                $0.streaming=false;$0.excludedFromContext=true
            }
            return true
        }
        guard let original=threads[target].first(where:{$0.id==submission.userEntry && $0.role=="user"}),
              job.prompt==nil || job.prompt==original.text else { return false }
        let placed=submission.originalDraft.map{restoreDraftIfEmpty($0,in:target)} ?? false
        if partial != nil || (submission.originalDraft != nil && !placed) {
            retainFailedTurn(in:target,user:original.id,answer:answer,draft:submission.originalDraft,message:message,partial:partial)
            return true
        }
        threads[target].removeAll{$0.id==answer || $0.id==original.id}
        return true
    }
    private func follow(_ id:String,_ lane:Int,_ entry:UUID,initial:GhostJob) async throws {
        try validate(initial,id:id,lane:lane)
        var current=initial
        func showProgress(_ job:GhostJob) {
            showTaskStatus(job.status ?? job.state, in:lane)
            update(lane,entry){
                $0.text=job.draft ?? ""
                $0.activity=(job.actions ?? []).map{($0.ok ? "Completed: ":"Failed: ")+$0.name}
            }
        }
        if current.state=="running" {
            showProgress(current)
            do {
                try await api.stream("/api/jobs/live?id="+id) { type,_,data in
                    switch type {
                    case "job_snapshot", "done":
                        let packet=try JSONDecoder().decode(GhostJobFeedEvent.self,from:data)
                        guard let job=packet.job, (job.state=="running") == (type=="job_snapshot") else {
                            throw GhostError(message:"MSI returned an incomplete task receipt.")
                        }
                        try self.validate(job,id:id,lane:lane)
                        current=job
                    case "job_update":
                        let packet=try JSONDecoder().decode(GhostJobFeedEvent.self,from:data)
                        if let change=packet.update {
                            if let append=change.append { current.draft=(current.draft ?? "")+append }
                            else if let draft=change.draft { current.draft=draft }
                            if let status=change.status { current.status=status }
                            if let actions=change.actions { current.actions=actions }
                        }
                    default: return
                    }
                    if current.state=="running" { showProgress(current) }
                }
            } catch {
                try Task.checkCancellation()
                // Recover through the retained ID when streaming is unavailable or interrupted.
                while current.state=="running" {
                    current=try await api.get(GhostJob.self,"/api/jobs/status?id="+id)
                    try validate(current,id:id,lane:lane)
                    if current.state=="running" {
                        showProgress(current)
                        try await Task.sleep(nanoseconds:700_000_000)
                    }
                }
            }
        }
        guard jobIDs[String(lane)]==id else { return }
        if let result=current.result { apply(result,lane,entry) }
        else if !restoreDetachedFailure(current,answer:entry) {
            update(lane,entry){$0.streaming=false;$0.text=current.error ?? "Task ended without a confirmed result.";$0.detachedSubmission=nil}
        }
        if let problem=current.error { showTaskError(problem,in:lane) }
        let label=current.result?.approval != nil ? "Review required" : current.state=="completed" ? "Task finished" : current.state.capitalized
        showTaskStatus(label,in:lane)
        persist(flush:true)
        if storageLoaded, storageWarning==nil { remember(nil,lane:lane) }
    }
    func resumeJob() { resumeJob(in:lane) }
    private func resumeJob(in l:Int) {
        guard !storageRestoring,!exclusiveBusy,!runningLanes.contains(l),let id=jobIDs[String(l)] else { return }
        runningLanes.insert(l)
        showTaskError(nil,in:l)
        showTaskStatus("Recovering task…",in:l)
        laneOperations[l]=Task {
            var recovering: UUID?
            do {
                let j=try await api.get(GhostJob.self,"/api/jobs/status?id="+id)
                try validate(j,id:id,lane:l)
                let entryID: UUID
                if let existing=threads[l].last(where:{$0.role=="assistant" && $0.detachedID==id}) {
                    entryID=existing.id
                } else {
                    var submission: GhostDetachedSubmission? = nil
                    if let prompt=j.prompt,!prompt.isEmpty {
                        let user=GhostEntry(role:"user",text:prompt)
                        threads[l].append(user)
                        submission=GhostDetachedSubmission(userEntry:user.id,originalDraft:prompt)
                    }
                    let answer=GhostEntry(role:"assistant",text:"",streaming:true,detachedID:id,detachedSubmission:submission)
                    threads[l].append(answer)
                    entryID=answer.id
                }
                recovering=entryID
                update(l,entryID){$0.streaming=true;$0.detachedID=id}
                try await follow(id,l,entryID,initial:j)
            } catch {
                if let recovering { update(l,recovering){$0.streaming=false} }
                showTaskError("Could not recover task: "+error.localizedDescription,in:l)
                showTaskStatus("Task recovery unavailable",in:l)
            }
            runningLanes.remove(l)
            laneOperations.removeValue(forKey:l)
            persist()
        }
    }
    func stop() {
        let l=lane
        if preparingDetached.contains(l) {
            laneOperations[l]?.cancel()
        } else if let id=jobID {
            Task {
                do {
                    _=try await api.data("/api/jobs/cancel",body:["id":id])
                    if jobIDs[String(l)]==id { showTaskStatus("Cancellation requested on MSI",in:l) }
                } catch {
                    if jobIDs[String(l)]==id { showTaskError("Stop not confirmed: "+error.localizedDescription,in:l) }
                }
            }
        } else if let laneOperation=laneOperations[l] { laneOperation.cancel() }
        else { operation?.cancel() }
    }
    func clearRetainedJob() {
        guard !busy else { return }
        remember(nil,lane:lane); error="Local task reference cleared. Check MSI before repeating any work."
    }
    func resolve(_ approval:GhostApproval,entry:UUID,approve:Bool) {
        guard !hasRunningTask else { return }
        let l=lane
        exclusiveBusy=true;error=nil;status=approve ? "Executing approved command..." : "Rejecting..."
        operation=Task {
            do {
                if !approve {
                    let receipt=try await api.get(GhostReceipt.self,"/api/approval/resolve",body:["id":approval.id,"approve":false])
                    update(l,entry){$0.approval=nil;$0.receipt=receipt;$0.text="Command rejected. Nothing executed."}
                } else {
                    try await api.stream("/api/approval/resolve",body:["id":approval.id,"approve":true,"stream":true]) { type,packet,data in
                        if type=="receipt",let raw=packet["receipt"] {
                            let r=try JSONDecoder().decode(GhostReceipt.self,from:JSONSerialization.data(withJSONObject:raw))
                            self.update(l,entry){$0.receipt=r;$0.approval=nil}
                        } else if type=="status" || type=="tool" {
                            self.status=packet["content"] as? String ?? "Working..."
                        } else if type=="done" {
                            let r=try JSONDecoder().decode(GhostReceipt.self,from:data)
                            self.update(l,entry){$0.approval=nil;$0.receipt=r;$0.text=r.continuationError ?? (r.ok ? "Approved command completed." : "Approved command did not complete successfully.")}
                            if let next=r.continuation { self.apply(next,l,entry) }
                        }
                    }
                }
                status="Review resolved"
            } catch {
                self.error="Approval outcome not confirmed: "+error.localizedDescription+". Check MSI before retrying."
                update(l,entry){$0.approval=nil}
                status="Review interrupted"
            }
            exclusiveBusy=false;operation=nil
        }
    }
    func loadSettings() async {
        do {
            options=try await api.get(GhostOptions.self,"/api/options")
            let c=try await api.get(GhostConnectors.self,"/api/connectors")
            connectors=c.connectors; remoteStatus=c.msi
        } catch { settingsFeedback=error.localizedDescription }
    }
    func findProjects() async {
        guard !scanningProjects else { return }
        scanningProjects=true;projectScanStatus="Scanning Documents/Codex on MSI…"
        defer{scanningProjects=false}
        do {
            projectScan=try await api.get(GhostProjectScan.self,"/api/projects")
            projectScanStatus=""
        } catch {
            projectScan=nil;projectScanStatus=error.localizedDescription
        }
    }
    func checkRemote(_ target:String,_ check:String) async {
        guard !settingsBusy else { return }; settingsBusy=true;defer{settingsBusy=false}
        if check=="hardware" { settingsFeedback="Reading hardware over SSH…" }
        do {
            let data=try await api.data("/api/remote/check",body:["target":target,"check":check])
            let object=(try JSONSerialization.jsonObject(with:data)) as? [String:Any]
            remoteResult=object?["result"] as? String ?? String(decoding:data,as:UTF8.self)
            settingsFeedback=remoteResult.hasPrefix("Hardware inventory incomplete") ? "Hardware inventory incomplete." : "Read-only check completed."
        } catch { settingsFeedback=error.localizedDescription }
    }
    func captureRemote(_ target:String) async {
        guard !settingsBusy else{return};settingsBusy=true;defer{settingsBusy=false}
        do { remoteImage=try await api.data("/api/remote/screen",body:["target":target]);settingsFeedback="Screen captured." }
        catch { settingsFeedback=error.localizedDescription }
    }
    func addConnector(name:String,endpoint:String,token:String) async {
        guard !settingsBusy else{return};settingsBusy=true;defer{settingsBusy=false}
        do {
            _=try await api.data("/api/connectors/register",body:["name":name,"endpoint":endpoint,"token":token])
            await loadSettings();settingsFeedback="Connector discovered. Tool calls require approval."
        }catch{settingsFeedback=error.localizedDescription}
    }
    func removeConnector(_ id:String) async {
        do { _=try await api.data("/api/connectors/remove",body:["id":id]);await loadSettings() }
        catch{settingsFeedback=error.localizedDescription}
    }
}

