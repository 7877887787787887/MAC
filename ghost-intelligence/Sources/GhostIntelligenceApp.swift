import SwiftUI
import UIKit

private let ghostAccent=Color.primary

@main @MainActor
struct GhostIntelligenceApp: App {
    @StateObject private var store=GhostStore()
    @StateObject private var voice=GhostVoice()
    @AppStorage("native.theme") private var theme="dark"
    @Environment(\.scenePhase) private var phase
    @State private var tab=0
    var body: some Scene {
        WindowGroup {
            GhostPrivacyGate(store:store,voice:voice) {
            TabView(selection:$tab) {
                GhostWorkspaceView(store:store,voice:voice,tab:$tab).tabItem{Label("Workspace",systemImage:"rectangle.connected.to.line.below")}.tag(4)
                GhostRoot(store:store,voice:voice,tab:$tab).tabItem{Label("Chat",systemImage:"bubble.left.and.bubble.right")}.tag(0)
                GhostLibrary(store:store,tab:$tab).tabItem{Label("Library",systemImage:"books.vertical")}.tag(1)
                GhostTools(store:store,voice:voice,tab:$tab).tabItem{Label("Tools",systemImage:"square.grid.2x2")}.tag(2)
                GhostVoiceRoom(store:store,voice:voice,tab:$tab).tabItem{Label("Voice",systemImage:"waveform")}.tag(3)
            }
            .task { await store.start() }
            .onChange(of:phase) { value in
                if value == .active { Task { await store.refresh() } }
            }
            }
                .tint(ghostAccent)
                .preferredColorScheme(theme=="dark" ? .dark : theme=="light" ? .light : nil)
        }
    }
}

@MainActor struct GhostRoot: View {
    @ObservedObject var store:GhostStore
    @ObservedObject var voice:GhostVoice
    @Binding var tab:Int
    @State private var settings=false
    @State private var attachments=false
    @State private var navigation=false
    @State private var follow=true
    @State private var clearJob=false
    @State private var clearReply=false
    @AppStorage("native.haptics") private var haptics=true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus:Bool
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                Picker("Task",selection:Binding(get:{store.lane},set:{store.switchLane($0)})){
                    ForEach(0..<2,id:\.self){index in
                        Text("Task \(index+1)" + (store.isRunning(in:index) ? " · Running" : "")).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal,18)
                .padding(.top,6)
                .disabled(!store.canSwitchLane)
                if store.busy || store.health?.ready != true { connection }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:22) {
                            if store.storageRestoring {ProgressView("Opening local conversations...").frame(maxWidth:.infinity).padding(.vertical,40)}
                            else if store.entries.isEmpty && !focus { welcome }
                            ForEach(store.entries){entry in
                                GhostMessage(entry:entry,store:store,voice:voice)
                            }
                            if let error=store.error {
                                Label(error,systemImage:"exclamationmark.circle")
                                    .font(.footnote).foregroundStyle(.orange)
                                    .textSelection(.enabled)
                            }
                            if let _=store.jobID,!store.busy {
                                VStack(alignment:.leading,spacing:10){
                                    Text("Check the status of your MSI task.").font(.subheadline)
                                    Button("Reconnect to task"){store.resumeJob()}
                                    Button("Forget local task reference",role:.destructive){clearJob=true}
                                }.padding().background(.thinMaterial,in:RoundedRectangle(cornerRadius:18))
                            }
                            Color.clear.frame(height:2).id("bottom")
                        }.frame(maxWidth:760,alignment:.leading).padding(.horizontal,18).padding(.vertical,12).frame(maxWidth:.infinity,alignment:.topLeading)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of:store.entries.last?.text){_ in if follow && !store.entries.isEmpty {proxy.scrollTo("bottom",anchor:.bottom)}}
                    .onChange(of:store.entries.count){_ in if follow && !store.entries.isEmpty {proxy.scrollTo("bottom",anchor:.bottom)}}
                    .overlay(alignment:.bottomTrailing) {
                        if !store.entries.isEmpty && !focus { Button {
                            follow.toggle()
                            if follow {withAnimation(.easeOut(duration:0.18)){proxy.scrollTo("bottom",anchor:.bottom)}}
                        } label:{Image(systemName:follow ? "arrow.down.to.line" : "arrow.down").font(.system(size:15,weight:.semibold)).frame(width:40,height:40).background(.regularMaterial,in:Circle())}
                            .accessibilityLabel(follow ? "Pause automatic scrolling":"Follow latest message")
                            .padding(.trailing,14).padding(.bottom,8) }
                    }
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            .background(Color(uiColor:.systemBackground).ignoresSafeArea())
            .safeAreaInset(edge:.bottom,spacing:0){composer}
            .toolbar(.hidden,for:.tabBar)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.navigationBarLeading){
                    Button {navigation=true;focus=false} label:{Image(systemName:"line.3.horizontal").font(.system(size:20,weight:.medium))}
                        .accessibilityLabel("Open navigation").disabled(store.storageRestoring)
                }
                ToolbarItem(placement:.principal){
                    Menu {
                        Menu("Performance preset"){
                            Button("Fast"){store.applyPerformanceProfile("fast")}
                            Button("Adaptive"){store.applyPerformanceProfile("adaptive")}
                            Button("Quality"){store.applyPerformanceProfile("quality")}
                        }
                        Picker("Model",selection:$store.modelChoice){
                            Text("Automatic").tag("auto")
                            Text("Qwen 3.5 9B").tag("qwen3.5:9b")
                            Text("Qwen 3.5 4B").tag("qwen3.5:4b")
                        }
                        Toggle("Chat only",isOn:$store.chatOnly)
                        Button("Settings"){settings=true;focus=false}
                    }label:{
                        HStack(spacing:5){Text("Ghost").font(.headline);Image(systemName:"chevron.down").font(.caption2).foregroundStyle(.secondary)}
                    }.disabled(!store.canBranch)
                }
                ToolbarItem(placement:.navigationBarTrailing){
                    HStack {
                        Button {focus=false;tab=4} label:{Image(systemName:"rectangle.connected.to.line.below")}
                            .accessibilityLabel("Open Ghost Workspace")
                        Button {store.newChat()} label:{Image(systemName:"square.and.pencil")}
                            .accessibilityLabel("New chat")
                            .disabled(!store.canBranch)
                    }
                }
            }
            .sheet(isPresented:$navigation){
                NavigationStack{
                    List{
                        Section{
                            Button{navigation=false;tab=4}label:{Label("Ghost Workspace",systemImage:"rectangle.connected.to.line.below")}
                            Button{navigation=false;store.newChat()}label:{Label("New chat",systemImage:"square.and.pencil")}.disabled(!store.canBranch)
                            Button{navigation=false;tab=1}label:{Label("Search chats",systemImage:"magnifyingglass")}
                            Button{navigation=false;tab=2}label:{Label("Tools",systemImage:"square.grid.2x2")}
                            Button{navigation=false;tab=3}label:{Label("Voice",systemImage:"waveform")}
                        }
                        Section("Conversations"){
                            ForEach(0..<2,id:\.self){i in
                                Button{store.switchLane(i);navigation=false}label:{
                                    HStack {
                                        Text(store.threads[i].first(where: {$0.role == "user"})?.text ?? "Chat \(i + 1)").lineLimit(1)
                                        Spacer()
                                        if store.isRunning(in: i) { ProgressView().controlSize(.small).accessibilityLabel("Task running") }
                                        else if store.lane == i { Image(systemName: "checkmark") }
                                    }
                                }.disabled(!store.canSwitchLane)
                            }
                        }
                        Section{
                            LabeledContent("MSI",value:store.msiReachable ? "Connected":"Offline")
                        }
                    }.navigationTitle("Ghost").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){navigation=false}}}
                }.presentationDetents([.large])
            }
            .sheet(isPresented:$settings){GhostSettings(store:store,voice:voice)}
            .sheet(isPresented:$attachments){GhostAttachmentSheet(store:store)}
            .confirmationDialog("Forget the local task reference?",isPresented:$clearJob,titleVisibility:.visible){
                Button("Forget reference",role:.destructive){store.clearRetainedJob()}
                Button("Cancel",role:.cancel){}
            } message:{Text("This does not cancel or undo work on MSI. Inspect the computer before repeating it.")}
            .onChange(of:store.lane){_ in clearReply=false}
            .onChange(of:voice.transcript){value in if !value.isEmpty && store.canBranch {store.draft=value}}
        }
    }
    private var connection: some View {
        HStack(spacing:9){
            Circle().fill(store.msiReachable ? Color.green : Color.orange).frame(width:7,height:7)
            VStack(alignment:.leading,spacing:2){
                Text(store.status).font(.caption.weight(.medium)).lineLimit(2)
                Text(store.health?.model ?? "MSI / private local AI").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if store.busy {ProgressView().controlSize(.small)}
            else {Button {Task{await store.refresh(warm:true)}} label:{Image(systemName:"arrow.clockwise").font(.caption)}.accessibilityLabel("Refresh connection")}
        }.padding(.horizontal,18).padding(.vertical,10)
    }
    private var welcome: some View {
        VStack(spacing:22){
            Spacer(minLength:30)
            Text("What can I help with?").font(.system(size:29,weight:.semibold)).multilineTextAlignment(.center)
            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
                suggestion("Write code","chevron.left.forwardslash.chevron.right","Help me write and test some code")
                suggestion("Analyze an image","photo","Help me analyze an image")
                suggestion("Check my PC","gauge.with.dots.needle.67percent","Check my PC's current performance")
                suggestion("Make a plan","list.bullet.rectangle","Help me plan my next project")
            }
            Spacer(minLength:20)
        }.frame(maxWidth:.infinity).padding(.vertical,30)
    }
    private func suggestion(_ label:String,_ icon:String,_ text:String)->some View {
        Button{
            if label=="Analyze an image"{attachments=true}else{store.draft=text;focus=true}
        }label:{
            VStack(alignment:.leading,spacing:8){
                Image(systemName:icon).font(.system(size:20)).foregroundStyle(.secondary)
                Text(label).font(.subheadline.weight(.medium))
            }.padding(15).frame(maxWidth:.infinity,minHeight:86,alignment:.leading)
             .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:18))
        }.buttonStyle(.plain).disabled(!store.canBranch)
    }
    private var composer: some View {
        VStack(alignment:.leading,spacing:7){
            if let warning=store.storageWarning {Text(warning).font(.caption2).foregroundStyle(.orange)}
            if let issue=store.draftLengthIssue {Text(issue).font(.caption).foregroundStyle(.orange)}
            if !store.msiReachable && !store.busy {Text("Offline draft • Reconnect to send").font(.caption).foregroundStyle(.secondary)}
            if store.hasPendingReply && !store.busy {
                VStack(alignment:.leading,spacing:6){
                    Button("Recover reply"){focus=false;store.recoverReply()}
                        .buttonStyle(.borderedProminent)
                    Button("Forget reply reference",role:.destructive){clearReply=true}
                        .confirmationDialog("Forget this reply reference?",isPresented:$clearReply,titleVisibility:.visible){
                            Button("Forget reference",role:.destructive){store.forgetPendingReply()}
                            Button("Cancel",role:.cancel){}
                        }message:{Text("This removes the recovery reference from this iPhone. Work on MSI may already have happened. Check the outcome before sending again.")}
                }
            }
            if !voice.notice.isEmpty {Text(voice.notice).font(.caption).foregroundStyle(.secondary)}
            VStack(alignment:.leading,spacing:6){
                TextField("Ask anything",text:$store.draft,axis:.vertical)
                    .lineLimit(1...7).font(.body).focused($focus).padding(.horizontal,12).padding(.top,12)
                    .disabled(store.storageRestoring || store.busy || store.hasPendingApproval)
                HStack(spacing:10){
                    Button{focus=false;attachments=true}label:{Image(systemName:"plus").font(.system(size:20,weight:.medium)).frame(width:44,height:44).background(Color(uiColor:.tertiarySystemFill),in:Circle())}
                        .accessibilityLabel("Add attachments").disabled(!store.canBranch)
                    Menu{
                        Button("Fast response"){store.applyPerformanceProfile("fast")}
                        Button("Adaptive response"){store.applyPerformanceProfile("adaptive")}
                        Button("Quality response"){store.applyPerformanceProfile("quality")}
                        Toggle("Chat only",isOn:$store.chatOnly)
                        Toggle("Continue on MSI",isOn:$store.background)
                        Button("Tools"){tab=2;focus=false}
                    }label:{Image(systemName:"slider.horizontal.3").font(.system(size:18)).frame(width:44,height:44)}
                        .accessibilityLabel("Message tools").disabled(!store.canBranch)
                    Spacer()
                    Button{voice.toggleListening()}label:{
                        Image(systemName:voice.listening ? "mic.fill":"mic").font(.system(size:20)).foregroundStyle(voice.listening ? Color.red:Color.primary).frame(width:44,height:44)
                    }.accessibilityLabel(voice.listening ? "Stop dictation":"Dictate message").disabled(!voice.listening && !store.canBranch)
                    if store.isRecoveringReply {
                        Button("Cancel lookup"){store.stop()}.buttonStyle(.bordered)
                    }else if store.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !store.busy && !store.hasPendingApproval {
                        Button{focus=false;tab=3}label:{Image(systemName:"waveform").font(.system(size:19,weight:.semibold)).foregroundStyle(Color(uiColor:.systemBackground)).frame(width:44,height:44).background(Color.primary,in:Circle())}.accessibilityLabel("Open voice").disabled(store.storageRestoring)
                    }else{
                        Button{
                            if store.busy{store.stop()}else{if haptics{UIImpactFeedbackGenerator(style:.soft).impactOccurred()};voice.stopListening();focus=false;store.send()}
                        }label:{
                            Image(systemName:store.busy ? "stop.fill":"arrow.up").font(.system(size:20,weight:.semibold)).foregroundStyle(Color(uiColor:.systemBackground))
                                .frame(width:44,height:44).background(Color.primary,in:Circle())
                        }.disabled(!store.busy && !store.canSend).accessibilityLabel(store.busy ? "Stop task":"Send message")
                    }
                }.padding(.horizontal,8).padding(.bottom,8)
            }.background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:27))
            HStack(spacing:8){
                if store.chatOnly {Label("Chat only",systemImage:"bubble.left")}
                else {Label("Agent",systemImage:"bolt")}
                if store.background {Label("MSI background",systemImage:"server.rack")}
                Spacer()
                if voice.speaking {Button("Stop speech"){voice.stopAfterSentence()}}
            }.font(.caption2).foregroundStyle(.secondary).padding(.horizontal,6)
        }.padding(.horizontal,12).padding(.top,6).padding(.bottom,5).background(Color(uiColor:.systemBackground))
    }
}

@MainActor struct GhostMessage: View {
    let entry:GhostEntry
    @ObservedObject var store:GhostStore
    @ObservedObject var voice:GhostVoice
    @State private var confirm=false
    @AppStorage("native.action.copy") private var copyEnabled=true
    @AppStorage("native.action.share") private var shareEnabled=true
    @AppStorage("native.action.voice") private var voiceEnabled=true
    @AppStorage("native.chatSize") private var chatSize=0.0
    var body: some View {
        if entry.role=="user" {
            HStack {
                Spacer(minLength:34)
                Text(entry.text).textSelection(.enabled).padding(14)
                    .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:21))
                Button{store.editMessage(entry.id)}label:{Image(systemName:"pencil").font(.caption)}.accessibilityLabel("Edit message in new branch").disabled(!store.canBranch)
            }
        } else {
            VStack(alignment:.leading,spacing:11){
                HStack(spacing:6){
                    Text("Ghost").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    if entry.streaming {ProgressView().controlSize(.small)}
                }
                if entry.text.isEmpty {Text("Working...").font(.subheadline).foregroundStyle(.secondary)}
                else if entry.streaming {Text(entry.text).textSelection(.enabled)}
                else { GhostReplyContent(text: entry.text, chatSize: chatSize, allowCopy: copyEnabled, allowShare: shareEnabled) }
                if !entry.activity.isEmpty {
                    DisclosureGroup("Task activity"){
                        VStack(alignment:.leading,spacing:5){
                            ForEach(Array(entry.activity.enumerated()),id:\.offset){ _,value in
                                Text(value).font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }.padding(.top,6)
                    }.font(.caption)
                }
                if let result=entry.result {
                    if result.truncated == true {
                        Text("Reply reached its length limit. Ask Ghost to continue.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach((result.actions ?? []).filter{$0.approvalOnly != true}){action in GhostActionCard(action:action)}
                    if let usage=result.usage {
                        Text("\(result.model ?? "Local model")  •  \(usage.generatedTokens ?? 0) tokens  •  \(usage.rate) tok/s")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if let receipt=entry.receipt {
                    VStack(alignment:.leading,spacing:6){
                        Label(receipt.uncertain==true ? "Outcome unconfirmed" : receipt.executed==false ? "Not executed" : receipt.ok ? "Command completed":"Command failed",systemImage:receipt.ok && receipt.uncertain != true ? "checkmark.circle":"exclamationmark.circle")
                            .font(.subheadline.weight(.medium))
                        if let code=receipt.exitCode {Text("Exit code: \(code)").font(.caption)}
                        if let output=receipt.output {Text(output).font(.system(.caption,design:.monospaced)).textSelection(.enabled)}
                        if let errors=receipt.stderr,!errors.isEmpty {Text(errors).font(.caption).foregroundStyle(.orange).textSelection(.enabled)}
                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.thinMaterial,in:RoundedRectangle(cornerRadius:14))
                }
                if let approval=entry.approval {
                    VStack(alignment:.leading,spacing:10){
                        Label("Review \(approval.kind=="connector" ? "connector call":"command")",systemImage:"lock.shield").font(.headline)
                        Text(approval.target).font(.caption).foregroundStyle(.secondary)
                        Text(approval.reason).font(.subheadline)
                        Text(approval.command).font(.system(.footnote,design:.monospaced)).textSelection(.enabled).padding(10).frame(maxWidth:.infinity,alignment:.leading).background(Color(uiColor:.systemBackground),in:RoundedRectangle(cornerRadius:10))
                        Text("Single-use approval. Review the exact command and consequences.").font(.caption).foregroundStyle(.secondary)
                        HStack{
                            Button("Reject",role:.destructive){store.resolve(approval,entry:entry.id,approve:false)}.buttonStyle(.bordered)
                            Button("Approve & run"){confirm=true}.buttonStyle(.borderedProminent)
                        }.disabled(store.hasRunningTask)
                    }.padding(14).background(.thinMaterial,in:RoundedRectangle(cornerRadius:18))
                    .confirmationDialog("Run this exact command?",isPresented:$confirm,titleVisibility:.visible){
                        Button("Approve and execute"){store.resolve(approval,entry:entry.id,approve:true)}
                        Button("Cancel",role:.cancel){}
                    } message:{Text(approval.command)}
                }
                if !entry.streaming,!entry.text.isEmpty {
                    HStack(spacing:16){
                        if copyEnabled {Button {UIPasteboard.general.string=entry.text} label:{Image(systemName:"doc.on.doc")}.accessibilityLabel("Copy answer")}
                        if voiceEnabled {Button {voice.read(entry.text,rate:store.voiceRate)} label:{Image(systemName:"speaker.wave.2")}.accessibilityLabel("Read aloud")}
                        if shareEnabled {ShareLink(item:entry.text){Image(systemName:"square.and.arrow.up")}.accessibilityLabel("Share answer")}
                        Button{store.regenerateText(entry.id)}label:{Image(systemName:"arrow.clockwise")}.accessibilityLabel("Regenerate text without running tools").disabled(!store.canBranch || store.health?.ready != true)
                        Spacer()
                    }.font(.system(size:16)).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}
@MainActor private struct GhostReplyContent: View {
    let text: String
    let chatSize: Double
    let allowCopy: Bool
    let allowShare: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(GhostReplyBlock.parse(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case let .prose(value):
                    if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text((try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value))
                            .font(chatSize == 0 ? .body : .system(size: CGFloat(chatSize)))
                            .textSelection(.enabled).lineSpacing(4)
                    }
                case let .code(language, source):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(language.isEmpty ? "Code" : language).font(.caption.weight(.semibold))
                            Spacer()
                            if allowCopy {
                                Button { UIPasteboard.general.string = source } label: { Image(systemName: "doc.on.doc") }
                                    .accessibilityLabel("Copy code")
                            }
                            if allowShare {
                                ShareLink(item: source) { Image(systemName: "square.and.arrow.up") }
                                    .accessibilityLabel("Share code")
                            }
                        }.foregroundStyle(.secondary)
                        ScrollView(.horizontal) {
                            Text(verbatim: source).font(.system(.footnote, design: .monospaced))
                                .textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor struct GhostActionCard: View {
    let action:GhostAction
    @State private var expanded=true
    var body: some View {
        DisclosureGroup(isExpanded:$expanded){
            VStack(alignment:.leading,spacing:7){
                if let cmd=action.command ?? action.attemptedCommand {Text(cmd).font(.system(.caption,design:.monospaced)).textSelection(.enabled).foregroundStyle(.secondary)}
                if let preview=action.browserPreviewId { GhostBrowserPreview(id:preview) }
                if let out=action.output,!out.isEmpty {
                    Text(pretty(out)).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                    Button("Copy output"){UIPasteboard.general.string=out}.font(.caption)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
        } label:{
            HStack(spacing:6){
                Image(systemName:action.ok ? "checkmark.circle.fill":"exclamationmark.circle").foregroundStyle(action.ok ? Color.green:Color.orange)
                Text((action.check ?? action.name).replacingOccurrences(of:"_",with:" ")).font(.caption.weight(.medium))
                Spacer()
                if let ms=action.durationMs {Text("\(ms) ms").font(.caption2).foregroundStyle(.secondary)}
            }
        }.padding(12).background(.thinMaterial,in:RoundedRectangle(cornerRadius:15))
    }
    private func pretty(_ text:String)->String {
        guard let data=text.data(using:.utf8),let obj=try? JSONSerialization.jsonObject(with:data),
              let pretty=try? JSONSerialization.data(withJSONObject:obj,options:[.prettyPrinted,.sortedKeys]) else{return text}
        return String(decoding:pretty,as:UTF8.self)
    }
}
