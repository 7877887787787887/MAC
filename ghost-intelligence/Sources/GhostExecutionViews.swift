import SwiftUI
import UIKit

@MainActor struct GhostBrowserPreview:View {
    let id:String
    @State private var image:UIImage?
    @State private var error:String?
    @State private var fullscreen=false
    private let api=GhostAPI()
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            if let image {
                Button{fullscreen=true}label:{
                    Image(uiImage:image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:13))
                }.buttonStyle(.plain).accessibilityLabel("Open actual browser screenshot")
                Text("Actual isolated browser screenshot · tap to enlarge").font(.caption).foregroundStyle(.secondary)
            }else if let error{
                Text(error).font(.caption).foregroundStyle(.secondary)
            }else{ProgressView("Loading browser screenshot").font(.caption)}
        }.task{
            guard UUID(uuidString:id) != nil else {error="Invalid preview identifier.";return}
            do {
                let data=try await api.data("/api/browser/preview?id="+id)
                guard let decoded=UIImage(data:data) else {throw GhostError(message:"Invalid screenshot response.")}
                image=decoded
            }catch{self.error="Screenshot unavailable or expired."}
        }.fullScreenCover(isPresented:$fullscreen){
            NavigationStack{
                ScrollView([.horizontal,.vertical]){
                    if let image{Image(uiImage:image).resizable().scaledToFit().frame(minWidth:350)}
                }.navigationTitle("Browser screenshot").navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){fullscreen=false}}}
            }
        }
    }
}
@MainActor struct GhostJobDashboard:View {
    @State private var jobs:[GhostJobSummary]=[]
    @State private var notice="Loading retained MSI tasks..."
    @State private var loading=false
    private let api=GhostAPI()
    var body:some View {
        List {
            Section("Persistent receipts"){
                Text(notice).font(.footnote).foregroundStyle(.secondary)
                Button("Refresh"){Task{await refresh()}}.disabled(loading)
            }
            Section("Tasks"){
                if jobs.isEmpty && !loading {Text("No retained tasks.").foregroundStyle(.secondary)}
                ForEach(jobs){job in
                    NavigationLink {
                        GhostRetainedJob(id:job.id)
                    } label:{
                        VStack(alignment:.leading,spacing:6){
                            Text(job.prompt.isEmpty ? "MSI task":job.prompt).lineLimit(3)
                            Label(job.state.replacingOccurrences(of:"_",with:" "),systemImage:job.state=="running" ? "clock":job.state=="completed" ? "checkmark.circle":"exclamationmark.circle").font(.caption)
                            Text(Date(timeIntervalSince1970:job.startedAt/1000).formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary)
                        }.padding(.vertical,5)
                    }
                }
            }
        }.navigationTitle("Task receipts").task{await refresh()}
        .refreshable{await refresh()}
    }
    private func refresh()async{
        loading=true;defer{loading=false}
        do {
            let index=try await api.get(GhostJobIndex.self,"/api/jobs")
            jobs=index.jobs
            notice=index.journalReady ? "Encrypted on MSI. Receipts retained up to 24 hours. Recovery never automatically repeats commands.":"Persistent journal unavailable."
            if index.journalWarnings>0 {notice+=" Some receipts could not be read."}
        }catch{notice=error.localizedDescription}
    }
}
@MainActor struct GhostRetainedJob:View {
    let id:String
    @State private var job:GhostJob?
    @State private var error:String?
    @State private var loading=false
    private let api=GhostAPI()
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                if let job {
                    Text(job.prompt ?? "MSI task").font(.headline)
                    Text(job.state.replacingOccurrences(of:"_",with:" ")).font(.caption).foregroundStyle(.secondary)
                    Text(job.result?.reply ?? job.error ?? job.status ?? "No final result yet.").textSelection(.enabled)
                    ForEach((job.result?.actions ?? job.actions ?? []).filter{$0.approvalOnly != true}){action in GhostActionCard(action:action)}
                    if job.state=="running"{
                        Button("Stop this task",role:.destructive){
                            Task{
                                do{_=try await api.data("/api/jobs/cancel",body:["id":id]);await refresh()}
                                catch{self.error=error.localizedDescription}
                            }
                        }.buttonStyle(.bordered)
                    }
                }
                if let error{Text(error).font(.footnote).foregroundStyle(.orange)}
                Button("Refresh receipt"){Task{await refresh()}}.buttonStyle(.bordered).disabled(loading)
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
        }.navigationTitle("Task receipt").navigationBarTitleDisplayMode(.inline).task{await refresh()}
    }
    private func refresh()async{
        guard UUID(uuidString:id) != nil else{return}
        loading=true;defer{loading=false}
        do{job=try await api.get(GhostJob.self,"/api/jobs/status?id="+id);error=nil}
        catch{self.error=error.localizedDescription}
    }
}

