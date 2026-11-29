import AVFoundation
import SwiftUI

/// 读单词：系统自带的朗读，不联网、不花钱（用户 2026-10-21 要的）。机器音，读一个词够用。
@MainActor
enum Speech {
    private static let synthesizer: AVSpeechSynthesizer = {
        let made = AVSpeechSynthesizer()
        made.delegate = Release.shared
        return made
    }()

    static func say(_ text: String) {
        #if os(iOS)
        // 他在地铁上、排队时刷：手机多半开着静音键。默认的音频类别跟着静音键走，按了没声音像坏了；
        // `.playback` 不管静音键。`.duckOthers`：他在听歌就先压低一下，读完再还回去。
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
    }
}

/// 读完把声音还给别的 App —— 不交还的话，他听的歌会一直被压低。
private final class Release: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Release()

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

/// 音标 + 小喇叭。只给单词用。
struct SpeakButton: View {
    let word: String
    var phonetic: String = ""

    var body: some View {
        Button {
            Speech.say(word)
        } label: {
            HStack(spacing: 4) {
                if !phonetic.isEmpty { Text(phonetic) }
                Image(systemName: "speaker.wave.2.fill")
            }
        }
        .buttonStyle(.plain)
        // 不用紫色：刷那边卡片底色就是紫的，紫字摆上去看不清（用户 2026-10-21 说的）。
        .foregroundStyle(Palette.text)
        .help("读一下")
    }
}
