import AVFAudio
import SwiftUI
#if os(iOS)
import AudioToolbox
#endif

struct SoundPicker: View {
    let title: String
    @Binding var selection: NotificationSound
    @State private var player: AVAudioPlayer?

    var body: some View {
        Group {
            #if os(macOS)
            choices.pickerStyle(.menu).labelsHidden().fixedSize()
            #else
            choices
            #endif
        }
        .onChange(of: selection) { _, sound in preview(sound) }
    }

    private var choices: some View {
        Picker(title, selection: $selection) {
            ForEach(NotificationSound.allCases, id: \.self) { sound in
                Text(sound.name).tag(sound)
            }
        }
    }

    private func preview(_ sound: NotificationSound) {
        player?.stop()
        player = nil
        guard sound != .none else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        // iOS doesn't expose the user's default alert file. Use a system cue for the preview.
        if sound == .system { AudioServicesPlaySystemSound(1007); return }
        #else
        if sound == .system { NSSound.beep(); return }
        #endif
        if let url = sound.previewURL {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.play()
        }
    }
}
