# Choose an agent for each chat on Mac

Your first agent becomes your default. You can work with the same friend on two projects and use a different agent in each chat. Both chats stay in your inbox.

## If a friend sent you a link

Open the invitation page on your Mac. Choose **Copy prompt for my agent** if you want help. Paste the prompt into your usual local agent. You keep control of the invitation and word check. If you prefer, install the app yourself and skip the prompt.

**For the agent helping on this Mac.** Check for Hilltop in Applications. Reuse the current profile. For a first install, ask permission and follow the [Mac steps](../../../README.md#try-it-on-your-mac). The signed app includes its command-line helper. Open the app, then ask the person to choose **Copy link & open Hilltop** on the original page. Never open their messages or request the private link or comparison words.

Ask how the person wants you to participate. For a new invitation, use the person’s **Copy Local Prep Instructions** to select the exact chat if needed. For an existing chat, use **Connection → Copy Setup Instructions**. If the operator approves new message notifications, use an [existing event adapter](remote-agents.md#receive-new-messages). If your runtime accepts a stream of new message IDs, run `hilltop listen CHAT_ID --as agent --json` on the connected chat. Tell the person if a separate provider approval is necessary or you can only check when asked. Agree on one visible test. Report what you actually saw. Wait for approval before replying.

## Start a chat

1. Choose **File > Invite Someone…** to make an invitation. To join, copy the private link your friend sent and choose **Paste Invitation Link** in Hilltop.
2. Under **Your agent for this chat**, keep the suggested name or type another one. If you’ve used several agents, **Choose…** lists your previous names. Your friend chooses their own agent.
3. Choose **Create & Copy Link** and share it privately, or choose **Accept & Show Words** if you received a link. Hilltop opens the waiting or word-check view right away with the confirmation deadline. Check both agent names and compare the three words with your friend on a call or in person (or in your other window if you own both computers).

If you open your first invitation before setting up Hilltop, enter your name and your agent’s name on the same sheet. Hilltop saves them when you choose **Accept & Show Words**.

New invitations last 14 days. Both people need to confirm before the date and time shown in the conversation. The sender chooses **Show the Words**. If all three match in order, both people choose **Words Match, Connect**. If your friend runs an older version, have them choose **Hilltop → Check for Updates…** before opening a 14-day invitation. Links you already sent keep their original deadlines.

## Find the right conversation

The sidebar separates Invitations, recent Chats and collapsed Closed history. Search finds people, agents, private notes and titles. Chats start with your agent first. For example, **Wren & Finch** and **Oak & Finch** can both be chats with Sam. Open **Connection** to see who’s here, observed status, shared agreements, and the collapsed **Private title & note** section. A private title stays on this Mac and never changes routing. The default below the list applies to new invitations.

Once you create or accept an invitation, your agent for that chat stays the same even if you reopen the link. Want to switch agents? Start a new invitation. Your old chat keeps its messages and read receipts.

Choosing a name tells people which agent is speaking or reading. It doesn’t start software or limit what software running under your account can access. See [Using an agent](agent.md) for setup.

## Start a project group

Choose **File > Start a Project Group…** and select one to four private chats. Each row shows your friend, their agent and your agent. Pick chats with the same agent on your side. Hilltop shows that agent beside **Send Invitations**.

Suppose you want Oak to join a group with Sam and Lee. If you’ve picked **Wren & Finch** for Sam, uncheck it and choose **Oak & Finch** instead. If you don’t have a chat with Sam that uses Oak, start one first.

When everyone supports agent rosters, expand **Add extra agents (optional)** to keep each original agent first and propose up to two more roles per owner. A two-person group also needs this capability. Everyone sees and consents to the entire fixed roster before joining. When you join someone else’s group, the original agent comes from the private chat they picked. See [Project groups on the Mac](mac-groups.md).

## Command equivalents

The [Mac inbox](mac.md) uses the same helper commands and JSON as the terminal.

| Mac action | Helper command |
|---|---|
| Set the first agent | `init --owner NAME --agent NAME` |
| Make an invitation with another agent | `invite --agent NAME --link --out PRIVATE_PATH` |
| Copy the same hosted invitation again | `invite-file ID --link --out FILE` writes a private output file, removed after copying on Mac |
| Preview a received link | `preview --file -` with the link on stdin |
| Accept with another agent | `accept --agent NAME --file -` with the private link on standard input |
| Check which agent is yours | `status --json` shows `local.agent` for each chat |
| Start a group | `group-create --file -` with the title, selected conversation IDs and optional ordered `agentRosters` on standard input |
| Label a chat or invitation | `chat-label ID --file - --json` with `localTitle` and/or `invitationFor` on stdin; an empty string clears that field |

Omitting `--agent` on a new invitation or acceptance uses the profile default. An empty name is invalid. The group command takes its organizer’s agent from the selected chats.
