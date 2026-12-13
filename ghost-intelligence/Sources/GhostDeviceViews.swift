import SwiftUI
import Charts
import UIKit

struct GhostTelemetry:Decodable,Identifiable{
    struct RAM:Decodable{let total:Double;let used:Double}
    struct GPU:Decodable{let name:String?;let percent:Double?;let usedMiB:Double;let totalMiB:Double;let temperatureC:Double?}
    struct Disk:Decodable{let drive:String;let totalBytes:Double;let availableBytes:Double}
    struct Model:Decodable,Identifiable{
        let name:String;let totalBytes:Double;let gpuBytes:Double
        var id:String{name}
    }
    struct Adapter:Decodable,Identifiable{
        let name:String;let receiveBytesPerSecond:Double?;let sendBytesPerSecond:Double?
        var id:String{name}
    }
    let at:Double
    let cpuPercent:Double?
    let ram:RAM
    let gpu:GPU?
    let disk:Disk?
    let models:[Model]?
    let network:[Adapter]
    let warnings:[String]
    var id:Double{at}
}
@MainActor struct GhostMonitor:View{
    @State private var samples:[GhostTelemetry]=[]
    @State private var error=""
    @State private var refreshing=false
    @Environment(\.scenePhase) private var phase
    private let api=GhostAPI()
    private func percent(_ n:Double?)->String{n.map{String(format:"%.1f%%",$0)} ?? "Sampling"}
    private func gib(_ n:Double)->String{String(format:"%.1f GiB",n/1073741824)}
    private func rate(_ n:Double?)->String{n.map{String(format:"%.1f KiB/s",$0/1024)} ?? "Sampling"}
    private func graph(_ name:String,_ value:String,_ pick:@escaping (GhostTelemetry)->Double?)->some View{
        VStack(alignment:.leading,spacing:8){
            Text(name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
            Chart(samples){sample in
                if let n=pick(sample){
                    LineMark(x:.value("Time",sample.at),y:.value("Percent",n)).interpolationMethod(.linear)
                }
            }.chartYScale(domain:0...100).chartXAxis(.hidden).chartYAxis(.hidden).frame(height:58)
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(.thinMaterial,in:RoundedRectangle(cornerRadius:19))
    }
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                if let s=samples.last{
                    Text("Sampled "+Date(timeIntervalSince1970:s.at/1000).formatted(date:.omitted,time:.standard)).font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
                        graph("CPU",percent(s.cpuPercent)){$0.cpuPercent}
                        graph("RAM",gib(s.ram.used)+" / "+gib(s.ram.total)){100*$0.ram.used/$0.ram.total}
                        graph("GPU",percent(s.gpu?.percent)){$0.gpu?.percent}
                        graph("VRAM",s.gpu.map{String(format:"%.0f / %.0f MiB",$0.usedMiB,$0.totalMiB)} ?? "Unavailable"){$0.gpu.map{100*$0.usedMiB/$0.totalMiB}}
                    }
                    if let name=s.gpu?.name {Text(name).font(.subheadline)}
                    if let temperature=s.gpu?.temperatureC {Label(String(format:"GPU temperature %.0f °C",temperature),systemImage:"thermometer").font(.headline)}
                    if let disk=s.disk {LabeledContent("System drive \(disk.drive)",value:gib(disk.availableBytes)+" available")}
                    ForEach(s.models ?? []){model in
                        LabeledContent("Ollama \(model.name)",value:gib(model.gpuBytes)+" on GPU of "+gib(model.totalBytes))
                    }
                    Text("Network adapters").font(.headline)
                    ForEach(s.network){n in
                        VStack(alignment:.leading,spacing:6){
                            Text(n.name).font(.subheadline.weight(.medium))
                            Text("RX "+rate(n.receiveBytesPerSecond)+"  TX "+rate(n.sendBytesPerSecond)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.thinMaterial,in:RoundedRectangle(cornerRadius:12))
                    }
                    ForEach(s.warnings,id:\.self){Text($0).font(.caption).foregroundStyle(.orange)}
                }else if error.isEmpty{ProgressView("Sampling actual MSI counters...")}
                if !error.isEmpty{Text(error).font(.footnote).foregroundStyle(.orange)}
                Button("Refresh"){Task{await refresh()}}.buttonStyle(.bordered).disabled(refreshing)
                Text("Read-only sampling every five seconds while this screen is visible and active. Network values are per interface; virtual adapters may overlap. No settings are changed.").font(.footnote).foregroundStyle(.secondary)
            }.padding(18).frame(maxWidth:760).frame(maxWidth:.infinity)
        }.navigationTitle("Live performance")
        .task{
            while !Task.isCancelled{
                if phase == .active{await refresh()}
                try? await Task.sleep(nanoseconds:5_000_000_000)
            }
        }
    }
    private func refresh()async{
        guard !refreshing else{return};refreshing=true;defer{refreshing=false}
        do{
            let sample=try await api.get(GhostTelemetry.self,"/api/telemetry")
            if samples.last?.at != sample.at{samples.append(sample);if samples.count>30{samples.removeFirst()}}
            error=""
        }catch{if !Task.isCancelled{self.error="Latest sample unavailable: "+error.localizedDescription}}
    }
}
@MainActor struct GhostRemoteDesktop:View{
    @State private var available=false
    @State private var connected=false
    @State private var picture:UIImage?
    @State private var busy=false
    @State private var notice=""
    @State private var mode="click"
    @State private var input=""
    @State private var key="enter"
    @State private var autoRefresh=false
    @State private var allowInput=false
    @State private var fullscreen=false
    @Environment(\.scenePhase) private var phase
    private let api=GhostAPI()
    private let keys=["enter","esc","tab","bsp","up","down","left","right"]
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Label(available ? "MSI desktop available":connected ? "Desktop tool unavailable":"MSI Control sign-in required",systemImage:available ? "desktopcomputer":"lock.shield").font(.headline)
                if !connected{
                    Link("Sign in to MSI Control in Safari",destination:URL(string:GhostAPI.origin+"/")!)
                    Text("Use the existing private web sign-in, then return here and refresh. The remote desktop screen itself is native.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Refresh connection"){Task{await check()}}.buttonStyle(.bordered).disabled(busy)
                if let picture{
                    screen(picture)
                    Button("Full screen"){fullscreen=true}.buttonStyle(.bordered)
                }
                HStack{
                    Button("Capture screen"){Task{await capture()}}.buttonStyle(.borderedProminent).disabled(!available || busy)
                    Toggle("Auto refresh",isOn:$autoRefresh).disabled(!available)
                }
                Toggle("Enable remote input",isOn:$allowInput).disabled(!available || picture==nil)
                controls
                if busy{ProgressView("Waiting for MSI...")}
                if !notice.isEmpty{Text(notice).font(.caption).foregroundStyle(.secondary)}
                Text("Touch sends a real remote action only when enabled. Read-only capture and click, right-click, scroll, selected keys and text are supported. This is refreshed screenshots, not a continuous VNC video stream.").font(.footnote).foregroundStyle(.secondary)
            }.padding(18).frame(maxWidth:900).frame(maxWidth:.infinity)
        }.navigationTitle("MSI remote desktop").navigationBarTitleDisplayMode(.inline)
        .task{
            await check()
            while !Task.isCancelled{
                try? await Task.sleep(nanoseconds:3_000_000_000)
                if phase == .active && autoRefresh && available && !busy{await capture()}
            }
        }
        .onChange(of:phase){p in if p != .active{allowInput=false;autoRefresh=false}}
        .onDisappear{allowInput=false;autoRefresh=false}
        .fullScreenCover(isPresented:$fullscreen){
            NavigationStack{
                ScrollView{
                    VStack(spacing:10){
                        if let picture{screen(picture)}
                        controls
                    }.padding(10)
                }.navigationTitle("MSI").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){fullscreen=false}}}
            }
        }
    }
    private var controls:some View{
        VStack(alignment:.leading,spacing:10){
            Picker("Touch action",selection:$mode){
                Text("Click").tag("click");Text("Right click").tag("right_click");Text("Scroll up").tag("scroll_up");Text("Scroll down").tag("scroll_down")
            }.pickerStyle(.menu)
            HStack{
                Picker("Key",selection:$key){ForEach(keys,id:\.self){Text($0).tag($0)}}
                Button("Send key"){Task{await act(["kind":"key","key":key])}}.buttonStyle(.bordered)
            }
            HStack{
                TextField("Type into remote PC",text:$input).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                Button("Send"){let text=input;Task{if await act(["kind":"type","text":text]){input=""}}}.buttonStyle(.bordered).disabled(input.isEmpty || input.count>500)
            }
        }.disabled(!allowInput || !available || busy || picture==nil)
    }
    private func screen(_ image:UIImage)->some View{
        let width=CGFloat(image.cgImage?.width ?? Int(image.size.width)),height=CGFloat(image.cgImage?.height ?? Int(image.size.height))
        return GeometryReader{geo in
            let w=geo.size.width,h=geo.size.height
            Image(uiImage:image).resizable().frame(width:w,height:h).clipped()
                .gesture(SpatialTapGesture().onEnded{tap in
                    guard allowInput,available,!busy,w>0,h>0 else{return}
                    let x=Int(tap.location.x/w*width),y=Int(tap.location.y/h*height)
                    guard x>=0,y>=0,x<Int(width),y<Int(height) else{return}
                    Task{await act(["kind":mode,"x":x,"y":y])}
                })
        }.aspectRatio(width/max(1,height),contentMode:.fit).background(.black).clipShape(RoundedRectangle(cornerRadius:12))
    }
    private func check()async{
        guard !busy else{return};busy=true;defer{busy=false}
        do{let options=try await api.get(GhostOptions.self,"/api/options");connected=options.mcp.connected==true;available=options.mcp.desktop==true;if !available{allowInput=false;autoRefresh=false;picture=nil};notice=""}
        catch{available=false;connected=false;allowInput=false;autoRefresh=false;picture=nil;notice=error.localizedDescription}
    }
    private func capture()async{
        guard available,!busy else{return}
        busy=true;defer{busy=false}
        do{let bytes=try await api.data("/api/remote/screen",body:["target":"MSI"]);guard let image=UIImage(data:bytes) else{throw GhostError(message:"Invalid screen image.")};picture=image;notice="Screen captured"}
        catch{allowInput=false;autoRefresh=false;notice=error.localizedDescription}
    }
    @discardableResult private func act(_ action:[String:Any])async->Bool{
        guard available,allowInput,!busy,picture != nil else{return false}
        busy=true;defer{busy=false}
        do{let bytes=try await api.data("/api/remote/desktop",body:["target":"MSI","action":action]);guard let image=UIImage(data:bytes) else{throw GhostError(message:"Invalid remote action receipt.")};picture=image;notice="Action completed; screen updated";return true}
        catch{allowInput=false;autoRefresh=false;notice="Outcome unconfirmed: "+error.localizedDescription+". Inspect the PC before repeating.";return false}
    }
}

