#if os(macOS)
import SwiftUI

/// Pause briefly on the first face, then follow the pointer along the row.
struct HeaderMembers: View {
    @Environment(\.motion) private var motion
    @Environment(\.offscreen) private var offscreen
    @Environment(\.previewMember) private var preview
    @Environment(\.controlActiveState) private var activity
    @State private var hovered: Member.ID?
    @State private var visible: Member.ID?
    let chat: Chat

    var body: some View {
        HStack(spacing: 0) {
            ForEach(chat.roster.prefix(8)) { member in
                let showing = member.id == (offscreen ? preview : visible)
                ZStack { MemberIcon(member, in: chat, size: 24) }
                    .frame(width: 28, height: 30).contentShape(Rectangle())
                    .scaleEffect(showing && !motion.reduced ? 1.12 : 1)
                    .onHover { inside in
                        if inside { hovered = member.id }
                        else if hovered == member.id { hovered = nil }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(member.isMe ? "\(member.name), you" : member.label)
                    .accessibilityAddTraits(.isImage)
                    .overlay(alignment: .top) {
                        if showing {
                            MemberTip(member: member)
                                .offset(y: 36)
                                .transition(.opacity)
                        }
                    }
                    .transition(motion.rise)
            }
        }
        .animation(motion.quick, value: visible != nil)
        .animation(motion.quick, value: chat.roster.map(\.id))
        .task(id: hovered) {
            if visible == nil, hovered != nil {
                try? await Task.sleep(for: .milliseconds(140))
            }
            if !Task.isCancelled { visible = hovered }
        }
        .onChange(of: activity) { _, state in if state == .inactive { hovered = nil } }
    }
}

private struct MemberTip: View {
    @Environment(\.theme) private var theme
    @Environment(\.offscreen) private var offscreen
    let member: Member
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        // Keep even the last face's label inside the window. A longer name
        // can wrap to its full height without moving any of the icons.
        ViewThatFits(in: .horizontal) {
            bubble(label.fixedSize())
            bubble(label.frame(width: 152).fixedSize(horizontal: false, vertical: true))
        }
        .frame(width: 180).fixedSize(horizontal: false, vertical: true)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private func bubble(_ text: some View) -> some View {
        let content = text.padding(.horizontal, 14).padding(.vertical, 9)
        if #available(macOS 26, *), !offscreen {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(Color(theme.field), in: shape)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
    }

    private var label: some View {
        VStack(spacing: 2) {
            Text(member.name).font(theme.type.control.weight(.semibold)).foregroundStyle(Color(theme.ink))
            if let detail = member.isMe ? "You" : member.isMyAgent ? "Your agent" : member.ownership {
                Text(detail).font(theme.type.secondaryText).foregroundStyle(Color(theme.secondary))
            }
        }
        .multilineTextAlignment(.center)
    }
}

/// Offscreen proofs have no pointer.
private struct PreviewMember: EnvironmentKey { static let defaultValue: Member.ID? = nil }
extension EnvironmentValues {
    public var previewMember: Member.ID? { get { self[PreviewMember.self] } set { self[PreviewMember.self] = newValue } }
}
#endif
