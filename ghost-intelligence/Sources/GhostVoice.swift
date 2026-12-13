import SwiftUI
import AVFoundation
import Speech

@MainActor final class GhostVoice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var listening=false
    @Published var level:Float=0
    @Published var speaking=false
    @Published var paused=false
    @Published var transcript=""
    @Published var notice=""
    @Published var voiceIdentifier=UserDefaults.standard.string(forKey:"native.voiceIdentifier") ?? "" {
        didSet { UserDefaults.standard.set(voiceIdentifier,forKey:"native.voiceIdentifier") }
    }
    private let engine=AVAudioEngine()
    private let recognizer=SFSpeechRecognizer()
    private let speaker=AVSpeechSynthesizer()
    private var request:SFSpeechAudioBufferRecognitionRequest?
    private var recognition:SFSpeechRecognitionTask?
    private var tap=false
    private var generation=UUID()
    private var requesting=false
    private var sentences:[AVSpeechUtterance]=[]
    private var current:AVSpeechUtterance?
    override init() { super.init(); speaker.delegate=self }
    var voices:[AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter{ $0.language.hasPrefix("en") }.sorted{$0.name<$1.name}
    }
    func toggleListening() {
        if listening || requesting { stopListening(); return }
        guard recognizer?.supportsOnDeviceRecognition == true else {
            notice="On-device speech recognition unavailable. Use keyboard dictation."; return
        }
        stopSpeech(); transcript=""; requesting=true
        let token=UUID();generation=token
        SFSpeechRecognizer.requestAuthorization { [weak self] permission in
            Task { @MainActor in
                guard let self, self.generation==token else{return}
                guard permission == .authorized else {self.requesting=false;self.notice="Speech permission denied.";return}
                AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                    Task { @MainActor in
                        guard let self,self.generation==token else{return}
                        self.requesting=false
                        if granted { self.beginListening(token) } else {self.notice="Microphone permission denied."}
                    }
                }
            }
        }
    }
    private func beginListening(_ token:UUID) {
        guard let recognizer,recognizer.isAvailable else{notice="Speech recognition unavailable.";return}
        do {
            let audio=AVAudioSession.sharedInstance()
            try audio.setCategory(.record,mode:.measurement)
            try audio.setActive(true)
            let r=SFSpeechAudioBufferRecognitionRequest()
            r.requiresOnDeviceRecognition=true
            r.shouldReportPartialResults=true
            request=r
            let input=engine.inputNode,format=input.outputFormat(forBus:0)
            guard format.sampleRate>0,format.channelCount>0 else{stopListening();notice="No microphone input.";return}
            input.installTap(onBus:0,bufferSize:1024,format:format){ [weak self] buffer,_ in
                r.append(buffer)
                guard let samples=buffer.floatChannelData?[0],buffer.frameLength>0 else{return}
                var sum:Float=0
                let count=Int(buffer.frameLength)
                for i in 0..<count {let v=samples[i];sum += v*v}
                let amplitude=min(1,sqrt(sum/Float(count))*7)
                Task { @MainActor [weak self] in
                    guard let self,self.generation==token,self.listening else{return}
                    self.level=0.65*self.level+0.35*amplitude
                }
            }
            tap=true;engine.prepare();try engine.start()
            listening=true;notice="Listening on device..."
            recognition=recognizer.recognitionTask(with:r){[weak self] result,error in
                Task { @MainActor in
                    guard let self,self.generation==token else{return}
                    if let result {self.transcript=result.bestTranscription.formattedString}
                    if error != nil || result?.isFinal == true {
                        self.stopListening();self.notice="Review your transcript, then send."
                    }
                }
            }
        }catch{stopListening();notice="Microphone could not start: "+error.localizedDescription}
    }
    func stopListening(){
        generation=UUID();requesting=false
        if engine.isRunning {engine.stop()}
        if tap {engine.inputNode.removeTap(onBus:0);tap=false}
        request?.endAudio();recognition?.cancel();recognition=nil;request=nil
        listening=false;level=0
        if !speaking {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
    }
    func read(_ text:String,rate:Double){
        stopListening();stopSpeech()
        let safe=String(text.prefix(10000))
        guard !safe.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        var parts:[String]=[]
        safe.enumerateSubstrings(in:safe.startIndex..<safe.endIndex,options:.bySentences){sentence,_,_,_ in
            if let sentence,!sentence.isEmpty{parts.append(sentence)}
        }
        let voice=AVSpeechSynthesisVoice(identifier:voiceIdentifier) ?? AVSpeechSynthesisVoice(language:Locale.preferredLanguages.first ?? "en-US")
        sentences=(parts.isEmpty ? [safe]:parts).map{
            let u=AVSpeechUtterance(string:$0)
            u.voice=voice
            u.rate=AVSpeechUtteranceDefaultSpeechRate*Float(min(1.3,max(0.7,rate)))
            return u
        }
        do{
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            speaking=true;paused=false;notice="Reading aloud on device";next()
        }catch{notice="Audio playback unavailable.";sentences=[]}
    }
    func stopAfterSentence(){sentences=[];if paused{_ = speaker.continueSpeaking();paused=false};notice="Stopping after this sentence..."}
    func togglePause(){
        guard speaking else{return}
        if paused{if speaker.continueSpeaking(){paused=false;notice="Reading aloud on device"}}
        else{if speaker.pauseSpeaking(at:.word){paused=true;notice="Speech paused"}}
    }
    func stopSpeech(){
        current=nil;sentences=[];speaker.stopSpeaking(at:.immediate);speaking=false;paused=false
    }
    private func next(){
        guard !sentences.isEmpty else{
            speaking=false;paused=false;current=nil;notice=""
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            return
        }
        let u=sentences.removeFirst();current=u;speaker.speak(u)
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance){
        Task { @MainActor [weak self] in
            guard let self,self.current === utterance else{return};self.next()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didCancel utterance:AVSpeechUtterance){
        Task { @MainActor [weak self] in
            guard let self,self.current === utterance else{return};self.stopSpeech();self.notice=""
        }
    }
}

