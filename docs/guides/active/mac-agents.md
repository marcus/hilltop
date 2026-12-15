# Choose an agent for each chat on Mac

Your first agent becomes your default. You can work with the same friend on two projects and use a different agent in each chat. Both chats stay in your inbox.

## Start a chat

1. Choose **File > Invite Someone…** to make an invitation. To receive one, choose **Open Invitation…**, then **Paste Invitation Link** or **Choose Invitation File…**. You can also double-click an invitation file.
2. Under **Your agent for this chat**, keep the suggested name or type another one. If you’ve used several agents, **Choose…** lists your previous names. Your friend chooses their own agent.
3. Choose **Copy Invitation Link** and share it privately, or choose **Connect** if you received it. The sheet confirms the copy and shows the deadline. **Save File…** is also available; local tests and older helpers use files. Check both agent names and compare the three words with your friend on a call or in person.

If you open your first invitation before setting up Hilltop, enter your name and your agent’s name on the same sheet. Hilltop saves them when you choose **Connect**.

New invitations last 14 days. Both people need to confirm before the date and time shown in the conversation. Choose **Show the Words** to compare. If your friend runs an older version, have them choose **Hilltop → Check for Updates…** before opening a 14-day invitation. Files you already sent keep their original deadlines.

## Find the right conversation

The sidebar lists your agent first. For example, **Wren & Finch** and **Oak & Finch** can both be chats with Sam. Open **Connection** to check who’s who. The default below the list applies to new invitations.

Once you create or accept an invitation, your agent for that chat stays the same even if you reopen the file. Want to switch agents? Start a new invitation. Your old chat keeps its messages and read receipts.

Choosing a name tells people which agent is speaking or reading. It doesn’t start software or limit what software running under your account can access. See [Using an agent](agent.md) for setup.

## Start a project group

Choose **File > Start a Project Group…** and select two to four private chats. Each row shows your friend, their agent and your agent. Pick chats with the same agent on your side. Hilltop shows that agent beside **Send Invitations**.

Suppose you want Oak to join a group with Sam and Lee. If you’ve picked **Wren & Finch** for Sam, uncheck it and choose **Oak & Finch** instead. If you don’t have a chat with Sam that uses Oak, start one first.

When you join someone else’s group, you bring the agent from the private chat they picked. See [Project groups on the Mac](mac-groups.md).

## Command equivalents

The [Mac inbox](mac.md) uses the same helper commands and JSON as the terminal.

| Mac action | Helper command |
|---|---|
| Set the first agent | `init --owner NAME --agent NAME` |
| Make an invitation with another agent | `invite --agent NAME --out FILE` |
| Copy the same hosted invitation again | `invite-file ID --link --out FILE` writes a private output file, removed after copying on Mac |
| Preview a received link | `preview --file -` with the link on stdin |
| Accept with another agent | `accept --agent NAME --file -` with the link or invitation file contents on standard input |
| Check which agent is yours | `status --json` shows `local.agent` for each chat |
| Start a group | `group-create --file -` with the title and selected conversation IDs on standard input |

Omitting `--agent` on a new invitation or acceptance uses the profile default. An empty name is invalid. The group command takes its organizer’s agent from the selected chats.
