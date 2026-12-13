import SwiftUI
import UIKit

struct GhostBrowserState: Decodable {
    struct Link: Decodable {let title:String;let url:String}
    struct Event: Decodable {let at:Double;let label:String}
    let available:Bool
    let active:Bool
    let busy:Bool
    let mode:String
    let id:String?
    let source:String?
    let title:String?
    let previewId:String?
    let links:[Link]
    let events:[Event]
}
@MainActor struct GhostBrowserControl:View {
    @State private var state:GhostBrowserState?
    @State private var working=false
    @State private var notice=""
    @State private var url=""
    private let api=GhostAPI()
    private var human:Bool{state?.active==true && state?.mode=="human"}
    private var blocked:Bool{working || state==nil || state?.busy==true || state?.available != true}
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Label(state?.active==true ? (human ? "You control the browser":"AI controls the browser"):"No active browser",systemImage:human ? "hand.raised.fill":"globe").font(.headline)
                if state?.busy==true || working{ProgressView("Browser working")}
                HStack{
                    Button("Take control"){Task{await command("takeover")}}.buttonStyle(.borderedProminent).disabled(blocked || human)
                    Button("Return to AI"){Task{await command("release")}}.buttonStyle(.bordered).disabled(blocked || !human)
                }
                TextField("https://example.com/",text:$url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                HStack{
                    Button("Open page"){Task{await command("navigate",extra:["url":url])}}.buttonStyle(.borderedProminent).disabled(blocked || !human || url.isEmpty)
                    Button{Task{await command("scroll",extra:["direction":"up"])}}label:{Image(systemName:"arrow.up")}.buttonStyle(.bordered).disabled(blocked || !human || state?.source?.isEmpty != false)
                    Button{Task{await command("scroll",extra:["direction":"down"])}}label:{Image(systemName:"arrow.down")}.buttonStyle(.bordered).disabled(blocked || !human || state?.source?.isEmpty != false)
                }
                if let title=state?.title{Text(title).font(.title3.weight(.semibold))}
                if let source=state?.source{Text(source).font(.caption).textSelection(.enabled)}
                if let id=state?.previewId{GhostBrowserPreview(id:id).id(id)}
                if let links=state?.links,!links.isEmpty{
                    DisclosureGroup("Page links"){
                        ForEach(Array(links.enumerated()),id:\.offset){index,link in
                            Button(link.title){Task{await command("follow",extra:["index":index])}}.disabled(blocked || !human)
                        }
                    }
                }
                if let events=state?.events,!events.isEmpty{
                    DisclosureGroup("Browser activity"){
                        ForEach(Array(events.reversed().enumerated()),id:\.offset){_,event in
                            Text(Date(timeIntervalSince1970:event.at/1000).formatted(date:.omitted,time:.standard)+" "+event.label).font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }
                if !notice.isEmpty{Text(notice).font(.footnote).foregroundStyle(.orange)}
                HStack{
                    Button("Refresh"){Task{await refresh()}}.disabled(working)
                    Spacer()
                    Button("Close browser",role:.destructive){Task{await command("close")}}.disabled(blocked || state?.active != true)
                }.buttonStyle(.bordered)
                Text("Public HTTPS pages only. Read-only navigation, no page scripts or form entry. Return to AI unlocks navigation for future AI requests; it does not replay or restart a task. Sessions expire automatically.").font(.footnote).foregroundStyle(.secondary)
            }.padding(20).frame(maxWidth:740).frame(maxWidth:.infinity)
        }.navigationTitle("Isolated browser").navigationBarTitleDisplayMode(.inline)
        .task{
            while !Task.isCancelled {
                if !working{await refresh()}
                try? await Task.sleep(nanoseconds:3_000_000_000)
            }
        }
    }
    private func refresh() async {
        guard !working else{return}
        do{let next=try await api.get(GhostBrowserState.self,"/api/browser/status");if !working{state=next}}
        catch{if !Task.isCancelled{notice=error.localizedDescription}}
    }
    private func command(_ action:String,extra:[String:Any]=[:])async{
        guard !working else{return}
        working=true;defer{working=false}
        var body=extra;body["action"]=action;if let id=state?.id{body["id"]=id}
        do{state=try await api.get(GhostBrowserState.self,"/api/browser/control",body:body);notice=""}
        catch{notice=error.localizedDescription}
    }
}
