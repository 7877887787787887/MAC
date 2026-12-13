import SwiftUI
import UIKit

@MainActor struct GhostSettings: View {
    @ObservedObject var store:GhostStore
    @ObservedObject var voice:GhostVoice
    @Environment(\.dismiss) private var dismiss
    @AppStorage("native.theme") private var theme="dark"
    @AppStorage("native.haptics") private var haptics=true
    @AppStorage("native.action.copy") private var copyEnabled=true
    @AppStorage("native.action.share") private var shareEnabled=true
    @AppStorage("native.action.voice") private var voiceEnabled=true
    @AppStorage("native.chatSize") private var chatSize=0.0
    @State private var target="MSI"
    @State private var check="identity"
    @State private var connectorName=""
    @State private var connectorEndpoint=""
    @State private var connectorToken=""
    @State private var removeID:String?
    @State private var confirmRemove=false
    @State private var projectSearch=""
    private let checks:[(String,String)]=[
        ("identity","Computer name"),("hardware","Hardware inventory"),("gpu","GPU memory"),("ram","Memory usage"),
        ("storage","Disk space"),("cpu","CPU"),("services","Service status"),
        ("uptime","OS and uptime"),("processes","Processes"),("network","Network adapters"),
        ("disks","Physical disk health"),("listeners","Listening ports")
    ]
    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    LabeledContent("Server",value:"MSI / private HTTPS")
                    LabeledContent("AI",value:store.health?.ready==true ? "Connected":"Not verified")
                    LabeledContent("Active model",value:store.health?.model ?? "Unknown")
                    LabeledContent("GPU",value:store.health?.modelReady==true ? "Model ready":"Not loaded or unknown")
                    Button("Refresh connection"){Task{await store.refresh(warm:true);await store.loadSettings()}}
                    Text("Connect Tailscale on your iPhone to the authorized account. Certificate validation is not bypassed.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Performance") {
                    Picker("Quick preset",selection:Binding(get:{store.performanceProfile},set:{store.applyPerformanceProfile($0)})){
                        Text("Fast").tag("fast")
                        Text("Adaptive").tag("adaptive")
                        Text("Quality").tag("quality")
                    }
                    Toggle("Prepare GPU model on launch",isOn:$store.prewarmOnLaunch)
                    Text("Fast selects the smaller 4B model and concise answers. Adaptive uses automatic model selection and balanced answers. Quality selects 9B and detailed answers. Manual model/style settings override the preset. All modes retain tool approvals and verification.").font(.footnote).foregroundStyle(.secondary)
                    Text("Local history loads separately from the network. Turn off model preparation if you prefer lower idle resource use. Ghost will not evict another resident model just to prewarm.").font(.footnote).foregroundStyle(.secondary)
                }.disabled(!store.canBranch)
                Section("Intelligence") {
                    Picker("Model",selection:$store.modelChoice){
                        Text("Qwen3.5 9B").tag("qwen3.5:9b")
                        Text("Qwen3.5 4B").tag("qwen3.5:4b")
                        Text("Automatic").tag("auto")
                        Text("Bonsai 27B").tag("bonsai-2.5:27b")
                    }
                    Picker("Response style",selection:$store.style){
                        Text("Balanced").tag("balanced")
                        Text("Concise").tag("concise")
                        Text("Detailed").tag("detailed")
                    }
                    Toggle("Chat only (no tools)",isOn:$store.chatOnly)
                    Toggle("Automatic PC tools",isOn:$store.autoTools).disabled(store.chatOnly)
                    Toggle("Continue on MSI if disconnected",isOn:$store.background)
                    if store.modelChoice == "bonsai-2.5:27b" {
                        Text("Bonsai needs Chat only, no workspace, and Continue on MSI turned off.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Detached task receipts are encrypted on MSI for up to 24 hours. A server restart interrupts active tasks; recovery never replays commands.").font(.footnote).foregroundStyle(.secondary)
                    TextField("Personal preferences (no secrets)",text:$store.personal,axis:.vertical).lineLimit(3...6)
                }.disabled(store.busy)
                Section("Workspace") {
                    Picker("Project",selection:$store.project){
                        if let projects=store.options?.projects {
                            ForEach(projects){p in Text(p.id=="none" ? "Automatic task workspace":p.label).tag(p.id)}
                        }else{
                            Text("Automatic task workspace").tag("none")
                            Text("Custom Codex folder").tag("custom")
                        }
                    }
                    if store.project=="custom"{
                        TextField("Relative path inside Documents/Codex",text:$store.customPath).autocorrectionDisabled().textInputAutocapitalization(.never)
                    }
                    Button("Find MSI projects"){Task{await store.findProjects()}}.disabled(store.scanningProjects)
                    if !store.projectScanStatus.isEmpty {Text(store.projectScanStatus).font(.footnote).foregroundStyle(.secondary)}
                    if let scan=store.projectScan,!store.scanningProjects {
                        TextField("Search project folders",text:$projectSearch).autocorrectionDisabled().textInputAutocapitalization(.never)
                        let query=projectSearch.trimmingCharacters(in:.whitespacesAndNewlines)
                        let matches=scan.projects.filter{query.isEmpty||$0.path.localizedCaseInsensitiveContains(query)}
                        if matches.isEmpty {Text("No matching project folders.").font(.footnote)}
                        if matches.count>24 {Text("Showing 24 of \(matches.count) projects. Narrow your search to see more.").font(.footnote)}
                        ForEach(matches.prefix(24)){item in
                            Button {
                                store.project="custom";store.customPath=item.path
                            } label: {
                                VStack(alignment:.leading){Text(item.name);Text(item.path).font(.caption).foregroundStyle(.secondary)}
                            }
                        }
                        if scan.limited || scan.unreadable>0 {Text("Some folders were outside the scan or unavailable.").font(.footnote)}
                    }
                }.disabled(store.busy || store.hasPendingReply)
                Section("Remote computers") {
                    LabeledContent("Direct MSI SSH",value:store.remoteStatus?.directSSH==true ? "Ready":"Not verified")
                    LabeledContent("MSI Control",value:store.remoteStatus?.connected==true ? "Signed in":"Not signed in")
                    Picker("Computer",selection:$target){
                        if let targets=store.options?.targets {
                            ForEach(targets.keys.sorted(),id:\.self){key in Text(targets[key]?.label ?? key).tag(key)}
                        }else{Text("MSI").tag("MSI")}
                    }
                    Picker("Read-only check",selection:$check){ForEach(checks,id:\.0){item in Text(item.1).tag(item.0)}}
                    Button("Run diagnostic"){Task{await store.checkRemote(target,check)}}.disabled(store.settingsBusy)
                    if !store.remoteResult.isEmpty {
                        Text(store.remoteResult).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    }
                    Button("Capture remote screen"){Task{await store.captureRemote(target)}}.disabled(store.settingsBusy || store.remoteStatus?.desktop != true)
                    if let data=store.remoteImage,let image=UIImage(data:data){
                        Image(uiImage:image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:12))
                    }
                    if store.remoteStatus?.desktop != true {
                        Text("VNC capture requires an existing authenticated MSI Control session. Use the native MSI remote desktop screen under Tools after signing in through the private web page. Continuous VNC video is not implemented.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Custom MCP connectors") {
                    if store.connectors.isEmpty {Text("No custom connectors connected.").foregroundStyle(.secondary)}
                    ForEach(store.connectors){c in
                        DisclosureGroup("\(c.name) · \(c.tools.count) tools"){
                            Text(c.endpoint).font(.caption).foregroundStyle(.secondary)
                            ForEach(c.tools.indices,id:\.self){i in Text(c.tools[i].name).font(.caption)}
                            Button("Disconnect",role:.destructive){removeID=c.id;confirmRemove=true}
                        }
                    }
                    TextField("Connector name",text:$connectorName)
                    TextField("http://127.0.0.1:PORT/mcp",text:$connectorEndpoint)
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("Bearer token (optional)",text:$connectorToken)
                    Button("Discover and connect"){
                        let token=connectorToken;connectorToken=""
                        Task{await store.addConnector(name:connectorName,endpoint:connectorEndpoint,token:token)}
                    }.disabled(store.settingsBusy || connectorName.isEmpty || connectorEndpoint.isEmpty)
                    Text("Only trusted local MCP endpoints on MSI are accepted. The optional token stays in server memory; tool calls require approval.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Voice") {
                    Picker("Read-aloud voice",selection:$voice.voiceIdentifier){
                        Text("Automatic system voice").tag("")
                        ForEach(voice.voices,id:\.identifier){v in Text(v.name).tag(v.identifier)}
                    }
                    LabeledContent("Speaking rate",value:String(format:"%.2f×",store.voiceRate))
                    Slider(value:$store.voiceRate,in:0.7...1.3,step:0.05)
                    Button("Preview voice"){voice.read("Ghost Intelligence is ready.",rate:store.voiceRate)}
                    if voice.speaking {Button("Stop after sentence"){voice.stopAfterSentence()}}
                    Text("Dictation requires on-device recognition. Voice tab supports reviewed spoken turns and automatic reply playback. Continuous duplex is not implemented.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Appearance") {
                    Picker("Theme",selection:$theme){
                        Text("Dark glass").tag("dark")
                        Text("Light").tag("light")
                        Text("System").tag("system")
                    }
                }
                Section("Conversation controls") {
                    Toggle("Native haptics",isOn:$haptics)
                    Toggle("Copy action",isOn:$copyEnabled)
                    Toggle("Share action",isOn:$shareEnabled)
                    Toggle("Read aloud action",isOn:$voiceEnabled)
                    Picker("Answer text size",selection:$chatSize){
                        Text("System").tag(0.0)
                        Text("Compact").tag(15.0)
                        Text("Comfortable").tag(18.0)
                        Text("Large").tag(22.0)
                    }
                }
                Section("Privacy and version") {
                    GhostLockSetting()
                    LabeledContent("Version",value:Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unavailable")
                    Text("Native SwiftUI interface. No embedded website. Chats, drafts, workspaces and completed receipts are stored locally with iOS file protection. Settings and detached job identifiers are stored on the device. Inference and tools run on MSI.").font(.footnote)
                    Text("No cloud model fallback is enabled. New administrative commands outside the validated read boundary require approval.").font(.footnote)
                }
                if store.settingsBusy {ProgressView()}
                if !store.settingsFeedback.isEmpty {Section("Result"){Text(store.settingsFeedback).font(.footnote).textSelection(.enabled)}}
            }
            .navigationTitle("Ghost settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
            .task{await store.loadSettings()}
            .confirmationDialog("Disconnect this connector?",isPresented:$confirmRemove,titleVisibility:.visible){
                Button("Disconnect",role:.destructive){if let id=removeID{Task{await store.removeConnector(id)}}}
                Button("Cancel",role:.cancel){}
            }
        }
    }
}

