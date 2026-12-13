import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import PDFKit
import UIKit

@MainActor struct GhostAttachmentSheet: View {
    @ObservedObject var store:GhostStore
    @Environment(\.dismiss) private var dismiss
    @State private var importFile=false
    @State private var photo:PhotosPickerItem?
    @State private var camera=false
    @State private var title=""
    @State private var detail=""
    @State private var extracted=""
    @State private var picture:UIImage?
    @State private var showingPhoto=false
    @State private var imageQuestion="Describe this image and identify important details."
    @State private var warning=""
    @State private var loading=false
    @State private var selection=UUID()
    private var imageQuestionLengthIssue: String? {
        GhostMessageInput.lengthIssue(for:imageQuestion,limit:GhostMessageInput.imageQuestionLimit)
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18){
                    Text("Add reference material").font(.title2.weight(.semibold))
                    Text("Preview files on your iPhone. Reference text is added to an editable draft. Images are sent to MSI only when you select Analyze image.").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing:12){
                        Button{importFile=true}label:{Label("Files",systemImage:"folder").frame(maxWidth:.infinity).padding(8)}.buttonStyle(.bordered)
                        PhotosPicker(selection:$photo,matching:.images){Label("Photos",systemImage:"photo").frame(maxWidth:.infinity).padding(8)}.buttonStyle(.bordered)
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera){
                        Button{camera=true}label:{Label("Camera",systemImage:"camera").frame(maxWidth:.infinity).padding(8)}.buttonStyle(.bordered)
                    }
                    if loading{ProgressView("Opening locally...")}
                    if !title.isEmpty{
                        VStack(alignment:.leading,spacing:9){
                            Label(title,systemImage:picture==nil ? "doc.text":"photo").font(.headline)
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                            if let picture{
                                Button{showingPhoto=true}label:{
                                    Image(uiImage:picture).resizable().scaledToFit().frame(maxHeight:290).clipShape(RoundedRectangle(cornerRadius:14))
                                }.buttonStyle(.plain).accessibilityLabel("Open full size photo preview")
                                Text("Tap the photo to enlarge. Pinch to zoom in the preview.").font(.caption).foregroundStyle(.secondary)
                            }
                            if !extracted.isEmpty{
                                Text("Extracted text (editable after insertion)").font(.caption.weight(.medium))
                                Text(extracted).font(.footnote).textSelection(.enabled)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }.padding(16).background(.thinMaterial,in:RoundedRectangle(cornerRadius:20))
                    }
                    if !warning.isEmpty{Text(warning).font(.footnote).foregroundStyle(.orange)}
                    if let picture {
                        TextField("Ask about this image",text:$imageQuestion,axis:.vertical).lineLimit(2...6)
                            .padding(12).background(.thinMaterial,in:RoundedRectangle(cornerRadius:14))
                        if let issue=imageQuestionLengthIssue {Text(issue).font(.caption).foregroundStyle(.orange)}
                        Button{
                            let size=picture.size
                            guard size.width>0,size.height>0 else{warning="Invalid image dimensions.";return}
                            let scale=min(1,1280/max(size.width,size.height))
                            let target=CGSize(width:max(1,(size.width*scale).rounded()),height:max(1,(size.height*scale).rounded()))
                            let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
                            let resized=UIGraphicsImageRenderer(size:target,format:format).image{ctx in
                                UIColor.white.setFill();ctx.fill(CGRect(origin:.zero,size:target))
                                picture.draw(in:CGRect(origin:.zero,size:target))
                            }
                            guard let jpeg=resized.jpegData(compressionQuality:0.78),jpeg.count<=2*1024*1024 else{warning="Image could not be resized below 2 MB.";return}
                            if store.analyzeImage(jpeg,question:imageQuestion,title:title) {dismiss()}
                        }label:{Label("Analyze image on MSI",systemImage:"eye").frame(maxWidth:.infinity).padding(9)}
                        .buttonStyle(.borderedProminent)
                        .disabled(!store.canBranch || store.hasRunningTask || store.health?.ready != true || imageQuestion.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || imageQuestionLengthIssue != nil)
                        Text("Uses the local GPU vision model. No tools, commands, or cloud upload. Only the text answer is saved to chat history.").font(.caption).foregroundStyle(.secondary)
                    }
                    if !extracted.isEmpty{
                        Button{
                            let prefix="\n\n[Reference document: "+title+"]\n"
                            let suffix="\n[End reference document]"
                            let remaining=store.messageLimit-store.draft.utf16.count-prefix.utf16.count-suffix.utf16.count
                            guard remaining>0 else{warning="The message is full. Shorten the draft first.";return}
                            let text=String(decoding:extracted.utf16.prefix(remaining),as:UTF16.self)
                            store.draft += prefix+text+suffix
                            store.chatOnly=true
                            dismiss()
                        }label:{Label("Add text to draft",systemImage:"plus.bubble").frame(maxWidth:.infinity).padding(9)}
                            .buttonStyle(.borderedProminent).disabled(!store.canBranch)
                        Text("Adds the excerpt that fits in the draft and enables Chat only. Review the draft before sending.").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(20).frame(maxWidth:620).frame(maxWidth:.infinity)
            }.navigationTitle("Attachments").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
            .fileImporter(isPresented:$importFile,allowedContentTypes:[.plainText,.sourceCode,.json,.xml,.commaSeparatedText,.pdf,.image,.audio],allowsMultipleSelection:false){result in
                switch result{
                case .success(let urls):if let url=urls.first{open(url)}
                case .failure(let e):warning=e.localizedDescription
                }
            }
            .onChange(of:photo){item in
                guard let item else{return}
                let token=UUID();selection=token;reset();loading=true
                Task{
                    defer{if selection==token{loading=false}}
                    do{
                        guard let data=try await item.loadTransferable(type:Data.self),selection==token else{return}
                        guard data.count<=12*1024*1024,let image=UIImage(data:data) else{warning="Photo exceeds the 12 MB preview limit or is unsupported.";return}
                        picture=image;title="Selected photo";detail=ByteCountFormatter.string(fromByteCount:Int64(data.count),countStyle:.file);warning="Local preview. Choose Analyze image to send a resized copy to MSI."
                    }catch{if selection==token{warning=error.localizedDescription}}
                }
            }
            .sheet(isPresented:$showingPhoto){
                NavigationStack{
                    if let picture{
                        GhostZoomablePhoto(image:picture)
                            .ignoresSafeArea(edges:.bottom)
                            .navigationTitle(title)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar{
                                ToolbarItem(placement:.confirmationAction){
                                    Button("Done"){showingPhoto=false}
                                }
                            }
                    }
                }
            }
            .fullScreenCover(isPresented:$camera){
                GhostCamera{image in
                    selection=UUID();reset()
                    if let image {picture=image;title="Camera capture";detail="Local camera preview";warning="Camera preview stays local until you choose Analyze image."}
                    camera=false
                }.ignoresSafeArea()
            }
        }
    }
    private func reset(){title="";detail="";extracted="";picture=nil;warning="";loading=false}
    private func open(_ url:URL){
        selection=UUID();reset()
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        do{
            let values=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.contentTypeKey])
            guard values.isRegularFile==true,let bytes=values.fileSize,bytes<=12*1024*1024 else{throw GhostError(message:"Choose a regular file up to 12 MB.")}
            title=url.lastPathComponent;detail=ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)
            let type=values.contentType ?? UTType(filenameExtension:url.pathExtension) ?? .data
            if type.conforms(to:.image){
                let data=try Data(contentsOf:url)
                guard let image=UIImage(data:data) else{throw GhostError(message:"Unsupported image.")}
                picture=image;warning="Local preview. Choose Analyze image to send a resized copy to MSI."
            }else if type.conforms(to:.pdf){
                guard let pdf=PDFDocument(url:url),!pdf.isLocked else{throw GhostError(message:"PDF cannot be opened or is password protected.")}
                detail += " · \(pdf.pageCount) pages"
                var text=""
                for i in 0..<min(20,pdf.pageCount){
                    text += (pdf.page(at:i)?.string ?? "")+"\n"
                    if text.utf16.count>=4000{break}
                }
                extracted=String(decoding:text.utf16.prefix(4000),as:UTF16.self).trimmingCharacters(in:.whitespacesAndNewlines)
                warning=extracted.isEmpty ? "No embedded text found. Scanned PDFs need a separate OCR feature.":"Preview limited to the first 20 pages and 4,000 UTF-16 units."
            }else if type.conforms(to:.audio){
                warning="Audio metadata is available, but audio transcription or model upload is not implemented."
            }else{
                guard bytes<=1024*1024,let text=String(data:try Data(contentsOf:url),encoding:.utf8) else{throw GhostError(message:"Choose a UTF-8 text file up to 1 MB.")}
                extracted=String(decoding:text.utf16.prefix(4000),as:UTF16.self)
                if text.utf16.count>4000{warning="Preview limited to the first 4,000 UTF-16 units."}
            }
        }catch{warning=error.localizedDescription}
    }
}

struct GhostCamera:UIViewControllerRepresentable {
    let completion:(UIImage?)->Void
    func makeUIViewController(context:Context)->UIImagePickerController{
        let picker=UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate=context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController:UIImagePickerController,context:Context){}
    func makeCoordinator()->Coordinator{Coordinator(completion)}
    final class Coordinator:NSObject,UIImagePickerControllerDelegate,UINavigationControllerDelegate{
        let completion:(UIImage?)->Void
        init(_ completion:@escaping (UIImage?)->Void){self.completion=completion}
        func imagePickerControllerDidCancel(_ picker:UIImagePickerController){completion(nil)}
        func imagePickerController(_ picker:UIImagePickerController,didFinishPickingMediaWithInfo info:[UIImagePickerController.InfoKey:Any]){
            completion(info[.originalImage] as? UIImage)
        }
    }
}


