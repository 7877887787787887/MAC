import SwiftUI
import UIKit

@MainActor struct GhostLibrary: View {
    @ObservedObject var store:GhostStore
    @Binding var tab:Int
    @State private var search=""
    @State private var deleting:GhostArchive?
    var filtered:[GhostArchive] {
        let q=search.trimmingCharacters(in:.whitespacesAndNewlines)
        return store.archives.filter{q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || $0.entries.contains{$0.text.localizedCaseInsensitiveContains(q)}}
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Current conversations") {
                    ForEach(0..<2,id:\.self){i in
                        Button {
                            store.switchLane(i);tab=0
                        }label:{
                            VStack(alignment:.leading,spacing:6){
                                Label("Chat \(i+1)",systemImage:"bubble.left.and.bubble.right")
                                Text(store.threads[i].first(where:{$0.role=="user"})?.text ?? "Empty conversation").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }.disabled(!store.canSwitchLane)
                    }
                    if !store.entries.isEmpty {
                        ShareLink(item:store.exportText(store.entries)){Label("Export current conversation",systemImage:"square.and.arrow.up")}
                    }
                }
                Section("Saved on this iPhone") {
                    if filtered.isEmpty {Text(search.isEmpty ? "New chats are archived here automatically." : "No matching conversations.").foregroundStyle(.secondary)}
                    ForEach(filtered){item in
                        Button {
                            store.openArchive(item.id);tab=0
                        }label:{
                            VStack(alignment:.leading,spacing:5){
                                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2)
                                Text(item.date.formatted(date:.abbreviated,time:.shortened)+" · \(item.entries.count) messages").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical,5)
                        }.disabled(!store.canBranch)
                        .contextMenu {
                            ShareLink(item:store.exportText(item.entries)){Label("Export text",systemImage:"square.and.arrow.up")}
                            Button(role:.destructive){deleting=item}label:{Label("Delete saved chat",systemImage:"trash")}
                        }
                    }
                }
                Section("Local storage") {
                    LabeledContent("Saved chats",value:String(store.archives.count))
                    LabeledContent("Archive size",value:ByteCountFormatter.string(fromByteCount:Int64(store.storageBytes),countStyle:.file))
                    if let warning=store.storageWarning{Text(warning).font(.footnote).foregroundStyle(.orange)}
                    Text("No cloud sync. Conversations use iOS file protection and are excluded from device backups. Nothing is submitted automatically when a connection returns.").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Library").searchable(text:$search,prompt:"Search saved chats")
            .confirmationDialog("Delete this saved conversation?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){
                Button("Delete conversation",role:.destructive){if let id=deleting?.id{store.removeArchive(id)};deleting=nil}
                Button("Cancel",role:.cancel){deleting=nil}
            }
        }
    }
}
private struct GhostShortcut:Codable,Identifiable {
    var id=UUID()
    var title:String
    var prompt:String
    var favorite:Bool=false
}
@MainActor struct GhostTools:View {
    @ObservedObject var store:GhostStore
    @ObservedObject var voice:GhostVoice
    @Binding var tab:Int
    @State private var settings=false
    @State private var editing=false
    @State private var title=""
    @State private var prompt=""
    @State private var query=""
    @AppStorage("native.shortcuts.v1") private var stored=Data()
    @AppStorage("native.haptics") private var haptics=true
    @State private var items:[GhostShortcut]=[
        .init(title:"PC performance",prompt:"Check MSI performance and identify actual bottlenecks.",favorite:true),
        .init(title:"Software updates",prompt:"Check available software updates. Do not install them.",favorite:true),
        .init(title:"Write and test code",prompt:"Help me create and test a program."),
        .init(title:"Inspect services",prompt:"Inspect running services and identify problems without changing settings."),
        .init(title:"Isolated Python",prompt:"Use your isolated Python sandbox to help me calculate or test something."),
        .init(title:"Storage health",prompt:"Check physical disk health and free storage on MSI.")
    ]
    private var ordered:[GhostShortcut] {
        items.filter{query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.prompt.localizedCaseInsensitiveContains(query)}.sorted{($0.favorite ? 0:1)<($1.favorite ? 0:1)}
    }
    var body:some View {
        NavigationStack {
            List {
                Section("MSI status") {
                    LabeledContent("Connection",value:store.msiReachable ? "Connected":"Offline or unknown")
                    LabeledContent("Model",value:store.health?.model ?? "Unknown")
                    LabeledContent("GPU",value:store.health?.modelReady==true ? "Ready":"Not loaded")
                    Button("Refresh"){Task{await store.refresh();await store.loadSettings()}}
                }
                Section("Task controls") {
                    LabeledContent("Current task",value:store.status)
                    if store.isRecoveringReply {Button("Cancel lookup"){store.stop()}}
                    else if store.busy {Button("Stop task",role:.destructive){store.stop()}}
                    else if store.hasPendingReply {Button("Recover reply"){tab=0;store.recoverReply()}}
                    else if store.jobID != nil {Button("Reconnect to task"){store.resumeJob()}}
                    NavigationLink("Task receipts"){GhostJobDashboard()}
                    NavigationLink("Isolated browser"){GhostBrowserControl()}
                    NavigationLink("Live performance"){GhostMonitor()}
                    NavigationLink("MSI remote desktop"){GhostRemoteDesktop()}
                    Button("Remote devices and connectors"){settings=true}
                }
                Section("Favorites and shortcuts") {
                    ForEach(ordered){item in
                        HStack {
                            Button {
                                store.draft=item.prompt;tab=0
                                if haptics{UISelectionFeedbackGenerator().selectionChanged()}
                            }label:{VStack(alignment:.leading,spacing:4){Text(item.title).font(.headline);Text(item.prompt).font(.caption).foregroundStyle(.secondary).lineLimit(2)}}
                                .buttonStyle(.plain).disabled(!store.canBranch)
                            Spacer()
                            Button {
                                if let i=items.firstIndex(where:{$0.id==item.id}){items[i].favorite.toggle();save()}
                            }label:{Image(systemName:item.favorite ? "star.fill":"star")}.buttonStyle(.borderless).accessibilityLabel(item.favorite ? "Remove favorite":"Add favorite")
                        }.padding(.vertical,6)
                    }
                    Button {editing=true}label:{Label("Add a custom shortcut",systemImage:"plus.circle")}
                    Text("Shortcuts fill the editable message field. They never execute a saved command or submit automatically.").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Tools").searchable(text:$query,prompt:"Find a shortcut")
            .task{if let value=try? JSONDecoder().decode([GhostShortcut].self,from:stored){items=value};await store.loadSettings()}
            .sheet(isPresented:$settings){GhostSettings(store:store,voice:voice)}
            .sheet(isPresented:$editing){
                NavigationStack{
                    Form{
                        TextField("Name",text:$title)
                        TextField("Prompt",text:$prompt,axis:.vertical).lineLimit(3...8)
                    }.navigationTitle("New shortcut").toolbar{
                        ToolbarItem(placement:.cancellationAction){Button("Cancel"){editing=false}}
                        ToolbarItem(placement:.confirmationAction){
                            Button("Save"){items.append(.init(title:String(title.prefix(70)),prompt:String(prompt.prefix(4000)),favorite:true));save();title="";prompt="";editing=false}
                                .disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || items.count>=60)
                        }
                    }
                }
            }
        }
    }
    private func save(){if let data=try? JSONEncoder().encode(items){stored=data}}
}
@MainActor struct GhostVoiceRoom:View {
    @ObservedObject var store:GhostStore
    @ObservedObject var voice:GhostVoice
    @Binding var tab:Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var waitingForAnswer=false
    @State private var reviewedText=""
    private var transcriptLengthIssue: String? {
        GhostMessageInput.lengthIssue(for:reviewedText,limit:store.messageLimit)
    }
    var body:some View {
        NavigationStack{
            ScrollView {
                VStack(spacing:24){
                    ZStack {
                        Circle().fill(Color.indigo.opacity(0.12)).frame(width:200,height:200)
                        Circle().fill(RadialGradient(colors:[Color.white.opacity(0.85),Color(red:0.66,green:0.60,blue:0.98),Color.indigo],center:.topLeading,startRadius:5,endRadius:160)).frame(width:158,height:158)
                            .scaleEffect(voice.listening ? 1+CGFloat(voice.level)*0.18 : 1)
                            .animation(reduceMotion ? nil:.spring(response:0.25,dampingFraction:0.75),value:voice.level)
                        Image(systemName:voice.listening ? "waveform":"sparkle").font(.system(size:45,weight:.medium)).foregroundStyle(.white)
                    }.padding(.top,40)
                    Text(voice.listening ? "Listening" : voice.speaking ? "Speaking" : "Voice").font(.largeTitle.weight(.semibold))
                    HStack(spacing:4){ForEach(0..<21,id:\.self){i in
                        Capsule().fill(Color.accentColor.opacity(0.8)).frame(width:5,height:5+CGFloat(voice.listening ? voice.level : 0)*CGFloat(14+(i%6)*6))
                    }}.frame(height:50).accessibilityLabel("Microphone input level")
                    Text(voice.notice.isEmpty ? "Talk to Ghost with on-device dictation.":voice.notice).font(.subheadline).foregroundStyle(.secondary)
                    if !reviewedText.isEmpty || voice.listening{
                        TextField("Review transcript",text:$reviewedText,axis:.vertical).lineLimit(2...8).frame(maxWidth:.infinity,alignment:.leading).padding(18).background(.thinMaterial,in:RoundedRectangle(cornerRadius:22)).disabled(voice.listening || store.busy)
                    }
                    if let issue=transcriptLengthIssue {Text(issue).font(.caption).foregroundStyle(.orange)}
                    HStack(spacing:18){
                        Button{voice.toggleListening()}label:{Label(voice.listening ? "Stop":"Speak",systemImage:voice.listening ? "stop.fill":"mic.fill").padding(9)}.buttonStyle(.borderedProminent).disabled(store.busy)
                        Button{voice.stopListening();store.draft=reviewedText;tab=0}label:{Label("Review",systemImage:"arrow.up.right").padding(9)}.buttonStyle(.bordered).disabled(reviewedText.isEmpty || !store.canBranch)
                    }
                    Button {
                        voice.stopListening()
                        store.draft=reviewedText
                        waitingForAnswer=store.send()
                    }label:{Label("Send and hear reply",systemImage:"arrow.up.circle.fill").frame(maxWidth:.infinity).padding(10)}
                    .buttonStyle(.borderedProminent).disabled(reviewedText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || voice.listening || !store.canBranch || store.health?.ready != true || transcriptLengthIssue != nil)
                    if waitingForAnswer && store.busy {ProgressView("Ghost is working...")}
                    if voice.speaking {Button(voice.paused ? "Resume speech":"Pause speech"){voice.togglePause()}}
                    if let answer=store.entries.last(where:{$0.role=="assistant" && !$0.streaming && $0.result != nil}){
                        Button{if voice.speaking{voice.stopAfterSentence()}else{voice.read(answer.text,rate:store.voiceRate)}}label:{Label(voice.speaking ? "Stop after sentence":"Read latest answer",systemImage:"speaker.wave.2")}
                    }
                    Text("Voice turns require you to review and send each transcript. The completed reply is read aloud. Tool approvals still require review in Chat. This is turn-based, not full-duplex live voice.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding(22).frame(maxWidth:600).frame(maxWidth:.infinity)
            }.navigationTitle("Voice").navigationBarTitleDisplayMode(.inline)
            .onChange(of:voice.transcript){value in reviewedText=value}
            .onChange(of:store.busy){busy in
                if !busy && waitingForAnswer {
                    waitingForAnswer=false
                    if store.hasPendingApproval || store.hasPendingReply {tab=0}
                    else if store.error==nil,let last=store.entries.last,last.role=="assistant",last.result != nil {voice.read(last.text,rate:store.voiceRate)}
                }
            }
            .onDisappear{waitingForAnswer=false;voice.stopListening()}
        }
    }
}

