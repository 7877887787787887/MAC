import SwiftUI
import LocalAuthentication

@MainActor final class GhostPrivacy:ObservableObject {
    @Published var unlocked=false
    @Published var authenticating=false
    @Published var message=""
    private var context:LAContext?
    private var generation=UUID()
    func lock(){
        generation=UUID()
        context?.invalidate();context=nil
        unlocked=false;authenticating=false;message=""
    }
    func unlock() async {
        guard !authenticating else{return}
        let c=LAContext()
        var error:NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error) else {
            message="Set a device passcode and configure Face ID or Touch ID in iOS Settings.";return
        }
        let token=UUID();generation=token;context=c;authenticating=true;message=""
        do{
            let ok=try await c.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Unlock your private Ghost conversations")
            guard generation==token else{return}
            unlocked=ok
            if !ok {message="Authentication was not completed."}
        }catch{
            guard generation==token else{return}
            message="Authentication not completed. Try again."
        }
        if generation==token {authenticating=false;context=nil}
    }
    static func verify() async throws {
        let c=LAContext()
        var error:NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error) else{
            throw GhostError(message:"Configure a device passcode before enabling app lock.")
        }
        guard try await c.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Confirm the Ghost app lock setting") else {
            throw GhostError(message:"Authentication not completed.")
        }
    }
}
@MainActor struct GhostPrivacyGate<Content:View>:View {
    @AppStorage("native.appLock") private var enabled=false
    @Environment(\.scenePhase) private var phase
    @StateObject private var privacy=GhostPrivacy()
    @ObservedObject var store:GhostStore
    @ObservedObject var voice:GhostVoice
    let content:()->Content
    init(store:GhostStore,voice:GhostVoice,@ViewBuilder content:@escaping ()->Content){self.store=store;self.voice=voice;self.content=content}
    var body:some View {
        ZStack {
            if !enabled || privacy.unlocked {content()}
            else {
                VStack(spacing:20){
                    Image(systemName:"lock.shield.fill").font(.system(size:58)).foregroundStyle(.indigo)
                    Text("Ghost is locked").font(.largeTitle.weight(.semibold))
                    Text("Unlock with Face ID, Touch ID or your device passcode.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        Task{await privacy.unlock()}
                    }label:{
                        Label("Unlock Ghost",systemImage:"faceid").frame(maxWidth:260).padding(10)
                    }.buttonStyle(.borderedProminent).disabled(privacy.authenticating)
                    if privacy.authenticating{ProgressView()}
                    if !privacy.message.isEmpty{Text(privacy.message).font(.footnote).foregroundStyle(.secondary)}
                }.padding(32).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(uiColor:.systemBackground))
            }
            if phase != .active {
                Color(uiColor:.systemBackground).ignoresSafeArea()
                    .overlay {Image(systemName:"lock.shield").font(.system(size:42)).foregroundStyle(.secondary)}
                    .allowsHitTesting(false)
            }
        }
        .onChange(of:phase){value in
            if value == .background {
                store.persist(flush:true);voice.stopListening();voice.stopSpeech()
                if enabled{privacy.lock()}
            }
        }
        .onChange(of:enabled){value in
            if value {privacy.lock()}
        }
    }
}
@MainActor struct GhostLockSetting:View {
    @AppStorage("native.appLock") private var enabled=false
    @State private var verifying=false
    @State private var notice=""
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            Toggle("Require device authentication",isOn:Binding(get:{enabled},set:{value in
                guard !verifying else{return}
                verifying=true
                Task{
                    defer{verifying=false}
                    do{try await GhostPrivacy.verify();enabled=value;notice=""}
                    catch{notice=error.localizedDescription}
                }
            })).disabled(verifying)
            Text("Optional Face ID / Touch ID or passcode lock. Locks when Ghost enters the background. The app switcher is covered while inactive.").font(.footnote).foregroundStyle(.secondary)
            if !notice.isEmpty{Text(notice).font(.caption).foregroundStyle(.orange)}
        }
    }
}

