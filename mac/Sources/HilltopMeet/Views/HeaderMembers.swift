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
    /// Everyone who has been here since this was made. Nil until then.
    @State private var known: Set<Member.ID>?
    let store: ChatStore, chat: Chat

    /// The first eight, counting people and agents alike.
    private var groups: [MemberGroup] {
        var room = 8
        return chat.groupedRoster.compactMap { group in
            guard room > 0 else { return nil }
            let shown = MemberGroup(lead: group.lead, agents: Array(group.agents.prefix(room - 1)))
            room -= 1 + shown.agents.count
            return shown
        }
    }

    var body: some View {
        let groups = groups
        HStack(spacing: 10) {
            ForEach(groups) { group in
                HStack(spacing: 2) {
                    face(group.lead, size: 24)
                    ForEach(group.agents) { face($0, size: 20) }
                }
            }
        }
        .animation(motion.quick, value: visible != nil)
        .animation(motion.quick, value: groups)
        .onChange(of: chat.members.map(\.id), initial: true) { _, now in known = (known ?? []).union(now) }
        .task(id: hovered) {
            // The label stays while the pointer crosses the space between two groups.
            if visible == nil || hovered == nil {
                try? await Task.sleep(for: .milliseconds(140))
            }
            if !Task.isCancelled { visible = hovered }
        }
        .onChange(of: activity) { _, state in if state == .inactive { hovered = nil } }
    }

    private func face(_ member: Member, size: CGFloat) -> some View {
        let showing = member.id == (offscreen ? preview : visible)
        return Button {
            hovered = nil; visible = nil
            store.memberPage = MemberPage(room: chat.id, member: member.id)
        } label: {
            MemberIcon(member, in: chat, size: size).modifier(LandsOnce(isNew: known?.contains(member.id) == false))
                .frame(width: size, height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .scaleEffect(showing && !motion.reduced ? 1.12 : 1)
            .onHover { inside in
                if inside { hovered = member.id }
                else if hovered == member.id { hovered = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(member.isMe ? "\(member.name), you" : member.label)
            .accessibilityHint("Shows profile")
            .overlay(alignment: .top) {
                if showing {
                    MemberTip(member: member)
                        .offset(y: 36)
                        .transition(.opacity)
                }
            }
            .transition(motion.reduced ? .identity : .opacity.combined(with: .offset(y: -10)))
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
            if let detail = member.isMe ? "You" : member.isMyAgent && member.absence == nil ? "Your agent" : member.whose {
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
