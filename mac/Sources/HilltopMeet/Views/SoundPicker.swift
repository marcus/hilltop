import AVFAudio
import SwiftUI
#if os(iOS)
import AudioToolbox
#endif

struct SoundPicker: View {
    #if os(macOS)
    @Environment(\.theme) private var theme
    #endif
    let title: String
    @Binding var selection: NotificationSound
    @State private var player: AVAudioPlayer?

    var body: some View {
        Group {
            #if os(macOS)
            // The system's own pop-up button keeps its words at one size.
            Menu { choices.pickerStyle(.inline).labelsHidden() } label: {
                HStack(spacing: 8) {
                    Text(selection.name)
                    Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium))
                }
                .font(theme.type.control)
            }
            .menuStyle(.button).buttonStyle(.bordered).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(title).accessibilityValue(selection.name)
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
