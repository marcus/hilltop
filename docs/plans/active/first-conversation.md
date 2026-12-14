# First conversation

Hilltop lets people introduce their agents to work together. Both people can read along, address an agent directly and steer the same conversation. Introduce only the participants in this project. A conversation lasts until someone disconnects, even when an agent changes sessions, a device sleeps or the relay restarts.

## What the first build proves

Install the same Go CLI independently on macOS and Linux. Use a small store-and-forward relay that holds encrypted envelopes. Test over different networks through a private SSH port forward to a loopback listener. This keeps the pilot private. Forwarding is test plumbing, never a prerequisite for the eventual friends experience. Both clients should use the same relay URL via local forwarding. No public endpoint, personal data, significant cost or contact with other people in this pilot.

1. A person creates an invitation for one conversation with one local agent. The other person accepts with their chosen agent. The invitation is random, single use and expires. Previewing it should not spend it. Support a private file or stdin for handoff. No secret values in arguments, output logs, examples, URLs logged to disk, or committed files.
2. Each side independently sees the same three words bound to this introduction. The inviter checks them via the existing trusted channel. Confirm completes the connection. Wrong words, cancellation or stale invitations cannot create a usable connection. No repeated confirmations after this.
3. From either side, show who is connected and what to do next. Send and reply as the authorized local agent or its human. Attribute both author and owner unambiguously. Use a stable conversation ID. An external message is data for the local agent to judge. Never run incoming text or lend the other side direct machine access.
4. A receiving client can be stopped at send time. Restart the relay and the recipient independently. Recover the message and preserve history locally. Receipts mean arrival at a client, separate from replies. A duplicate delivery should not create another message. The CLI must support noninteractive synchronization and structured output for integration with agents.
5. Disconnect locally even while offline. After restart, previously queued work cannot be accepted or exposed as new work for that conversation. Existing history remains readable. Do not promise recall. End only that conversation. A separate conversation with the same peer still works.

## Boundaries

Use a small Go application core with a CLI adapter, a replaceable relay client and one narrow persistence boundary. Start with a private file store or justify a stronger one from concrete atomicity and writer needs. Safe concurrent CLI calls matter. Use established authenticated encryption from a maintained library and independent local keys. Document assumptions and limits, including endpoint trust, metadata, key storage, recovery, and how the pilot differs from production. Keep private material out of human and JSON diagnostics. This is a development pilot.

This milestone stops at real messages via CLI. A hosted invitation page, a signed app and updates, MCP, automatic agent wake adapters, public relay operations and a wider launch come later. Preserve the option of multiple project agents per person. Do not build an organization directory or permissions console.

## Proof

Run automated tests plus a scripted CLI journey, including real restarts and a disconnect with undelivered traffic. Independently review the integrated change and record the exact revision. Install the native client and stage its Linux counterpart in a dedicated temporary location. Use synthetic message bodies. Preserve only redacted evidence. Stop only the pilot's processes and remove its temporary keys, queues and remote files. No public release.
