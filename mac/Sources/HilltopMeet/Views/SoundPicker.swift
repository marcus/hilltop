import AVFAudio
import SwiftUI
#if os(iOS)
import AudioToolbox
#endif

struct SoundPicker: View {
    @Environment(\.theme) private var theme
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var type
    #endif
    let title: String
    @Binding var selection: NotificationSound
    @State private var player: AVAudioPlayer?

    var body: some View {
        row.onChange(of: selection) { _, sound in preview(sound) }
    }

    #if os(macOS)
    // The system's own pop-up button keeps its words at one size.
    private var row: some View {
        HStack(spacing: 4) {
            play
            Menu { choices.pickerStyle(.inline).labelsHidden() } label: {
                HStack(spacing: 8) {
                    Text(selection.name)
                    Image(systemName: "chevron.up.chevron.down").font(theme.type.smallSymbol.weight(.medium))
                }
                .font(theme.type.control)
            }
            .menuStyle(.button).buttonStyle(.bordered).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(title).accessibilityValue(selection.name)
        }
    }
    #else
    // The whole row opens the menu, and the button lies on top of it beside the sound, or at the end once the sound has a line of its own.
    private var row: some View {
        let stacked = type.isAccessibilitySize
        return Menu { choices.pickerStyle(.inline) } label: {
            Group {
                if stacked {
                    VStack(alignment: .leading, spacing: 4) { Text(title); chosen }.padding(.trailing, 44).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 8) { Text(title); Spacer(minLength: 44); chosen }
                }
            }.foregroundStyle(Color(theme.ink)).multilineTextAlignment(.leading).padding(.vertical, 12).contentShape(Rectangle())
        }
        // As tall as a finger needs, in a row as tall as the others. Its middle can be under the button.
        .padding(.vertical, -12).accessibilityActivationPoint(.leading)
        .accessibilityLabel("\(title), \(selection.name)")
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) { play; if !stacked { chosen.hidden() } }
        }
    }
    private var chosen: some View {
        HStack(spacing: 6) {
            Text(selection.name)
            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }.foregroundStyle(Color(theme.accent))
    }
    #endif

    /// Everything else in the row is held by its ends, so nothing moves when there is nothing to play.
    @ViewBuilder private var play: some View {
        if selection != .none {
            #if os(macOS)
            ToolButton("Play \(selection.name)", symbol: "play.fill") { preview(selection) }
            #else
            Button { preview(selection) } label: {
                Image(systemName: "play.fill").foregroundStyle(Color(theme.accent)).frame(width: 44, height: 44, alignment: type.isAccessibilitySize ? .trailing : .center).contentShape(Rectangle())
            }.buttonStyle(.borderless).accessibilityLabel("Play \(selection.name)")
            #endif
        }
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
