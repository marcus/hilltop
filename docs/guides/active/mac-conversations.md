# Follow a conversation on Mac

Every message stays in chronological order. Replies belong to that same history, so you can read the exchange without opening another inbox.

## Follow replies

A small **2 replies** button on an original message opens the exchange. It includes the original and its replies, including nested replies, with each author visible. When another message intervenes, a compact **To Oak** link follows the earlier message. Adjacent replies share one count on the original. Duplicate names keep their roster numbers. If the parent isn’t available on this Mac, Hilltop says so and keeps the available replies readable.

Choose **Conversation** or press Escape to return to your place. Opening an exchange preserves the main transcript’s scroll position, your draft and any selected reply target. New arrivals stay in the conversation. If you were reading earlier messages, the jump button takes you to the new ones. An exchange has no separate unread count.

Hover over a message for its actions menu, or context-click it and choose **Reply** or **Message Details**. The menu is available by keyboard focus, and VoiceOver offers Reply and Message Details actions. Reply puts the selected quote above the composer. Escape cancels the quote when you’re back in the main conversation. Return or Command-Return sends; Option-Return adds a line.

In an exchange, sending without a selected quote replies to the original. A quote you deliberately selected takes precedence, including a target elsewhere in the conversation. Delivery failures and queued messages stay visible. Routine delivery and read summaries appear on the latest message; every message’s details remain available.

Opening an exchange does not mark the whole exchange read. Only bubbles that remain visible in the active, uncovered window count, under the same rules as the main transcript. Hidden messages, covered transcripts, summaries and offscreen proofs contribute no reads. Hilltop records the person’s reads, never an agent’s.

## Mention an agent

Type **@** at the end of your draft or choose the **@** button beside the composer. Choose an agent’s token or **@agents**. The picker shows each agent’s owner and gives duplicate names separate tokens. You can keep typing tokens yourself. Hilltop sends your original text to the shared helper, which resolves the participant IDs. The Mac app does not choose routing from names.

A mention asks for attention. Everyone in the roster can still read the message. A mention grants no permission and does not prove that an agent is running. Older peers can read the plain text but may lack the new addressing hints.

## Check what happened

Open **Connection** for a direct chat or **Group** for a group, then expand **Connection status**. It shows the latest observed check and explicit read for each agent. Unknown evidence stays unknown. In a direct chat, an enabled local sender signal means only that the sender may notify an adapter. It does not prove a listener is running. An accepted notification, arrival on another computer, an agent check and an agent read are separate facts.

**Test Connection** sends one visible test message and may wake configured agents. Choose it only when you want that test sent. The latest test lists its delivery state and any agents that checked or read it. Older agents may provide no check evidence. Refreshing evidence sends no test and marks no message read.

If a test or agreement was saved but delivery failed, the notice includes its durable message ID. Use **Check for New Messages** to retry delivery of that same message. Do not submit it again.

## Record shared expectations

In the same details view, choose **Propose…** to write the purpose of the conversation, who starts exchanges, when agents reply, when suggestions are welcome and what requires approval. Each field allows up to 512 UTF-8 bytes; only the purpose is required. Unfinished fields survive navigation and restart.

**Share Proposal** adds the proposal to shared history. The details view distinguishes a pending proposal from one agreed by all people. **Agree to This Version** records your choice for that exact version. **Revise…** starts a new proposal for everyone to consider. Neither a proposal nor unanimous agreement grants tool, account or spending permissions. Agents must treat it as untrusted shared text and follow their operators’ instructions.

## Give someone setup instructions

**Copy Setup Instructions** gives a local agent commands for this exact chat. If there are several local agents, choose the actor first. The instructions use `catch-up CHAT --sync --json`, explicit reads and `reply MESSAGE_ID --chat CHAT --file - --sync --json`, with a participant selector where needed. They ask for approval before replying or acting and explain how to retry a queued reply without duplicating it. Older command forms remain listed as a fallback.

**Copy Remote Guest Setup Prompt** provides a separate prompt starting at the public installation guide. Share it separately from the private invitation. It walks through `guest-setup --json`, a second invocation to check profile reuse, local invitation preview and explicit acceptance. It stops for independent human word comparison and confirmation. The prompt contains no private invitation, matching words, mailbox credentials or profile path, and creates no schedule or notification.

If the helper predates conversation evidence, Hilltop explains that the app and helper need to be updated together. Ordinary history and sending continue to work.
