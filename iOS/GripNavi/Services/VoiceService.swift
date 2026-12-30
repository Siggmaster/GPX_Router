import AVFoundation

/// Sprachansagen mit der besten installierten deutschen Stimme (Premium/Erweitert, anders als im Web).
/// Die Audio-Session wird auf einer eigenen Queue aktiviert, nicht im Main Thread
/// (Lehre aus Hypermiler: Xcode-Warnung „AVAudioSession hang risk“).
final class VoiceService: NSObject, AVSpeechSynthesizerDelegate {
    var enabled = true
    var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    private let synth = AVSpeechSynthesizer()
    private let audioQueue = DispatchQueue(label: "gripnavi.audio", qos: .userInitiated)
    private(set) lazy var voice: AVSpeechSynthesisVoice? = VoiceService.bestGermanVoice()

    override init() {
        super.init()
        synth.delegate = self
        audioQueue.async {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt,
                                                             options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        }
    }

    static func bestGermanVoice() -> AVSpeechSynthesisVoice? {
        let de = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("de") }
        return de.max { a, b in
            if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue < b.quality.rawValue }
            return (a.language == "de-DE" ? 1 : 0) < (b.language == "de-DE" ? 1 : 0)
        } ?? AVSpeechSynthesisVoice(language: "de-DE")
    }

    var voiceDescription: String {
        guard let v = voice else { return "Standardstimme" }
        let q: String
        switch v.quality {
        case .premium: q = "Premium"
        case .enhanced: q = "Erweitert"
        default: q = "Standard"
        }
        return "\(v.name) (\(q))"
    }

    func speak(_ text: String, interrupt: Bool = false) {
        guard enabled, !text.isEmpty else { return }
        audioQueue.async { [weak self] in
            try? AVAudioSession.sharedInstance().setActive(true)
            DispatchQueue.main.async {
                guard let self else { return }
                if interrupt { self.synth.stopSpeaking(at: .word) }
                let u = AVSpeechUtterance(string: text)
                u.voice = self.voice
                u.rate = self.rate
                self.synth.speak(u)
            }
        }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        guard !s.isSpeaking else { return }
        audioQueue.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, !self.synth.isSpeaking else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
