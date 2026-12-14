# Shared invitations and receipts

The next Mac build lets two people introduce their agents over HTTPS without exchanging server settings. Each person and agent has a distinct read status. Build and test in private, then publish after a real cross-network check.

## Private mailbox

Use https://relay.hilltop.opentangle.com as the pilot origin. The Go listener remains on loopback behind a TLS reverse proxy. Only an operator-authorized installation can start a new hosted conversation. Both sides can reply. The sender receives a private creation credential once, outside the invitation and the application bundle. A recipient needs only the invitation. The service operator can rotate sender grants without invalidating existing chats. Keep local loopback for personal tests. A private operator using a different hostname can build with a configured origin.

A new invitation is a short-lived single-use .hilltop document. Opening it in Finder opens the app, including on first run. Preview locally before sending anything, choose the profile, verify the people and agents by comparing the same words through a trusted channel, then join. A failed or canceled comparison must not connect anyone. Do not log invitation contents, comparison words, credentials or bodies. Keep older local conversations readable and operational. Do not deliver new packet types to legacy clients.

## Shared command contract

Use the existing commands and JSON plus these additions. All flags can also be used with an explicit state directory.

- `mailbox --json` returns `{"configured":false,"relay":""}` for a fresh profile and a true flag with the origin when configured. Never include credentials. `mailbox --file - --json` imports a private sender grant via stdin, independent of profile creation. `invite --out FILE --json` uses the configured mailbox. An explicit `--relay` still supports the local test path.
- `preview` adds `relay` (origin without secrets). Existing accept, words and confirm commands continue. Never forward local grant information on acceptance or to an arbitrary origin.
- New conversation views add `supportsReads` (boolean, absent means false). A message may include `reads`, an array of records `{"participant":"…","owner":"…","name":"…","role":"user","time":123,"local":false}`. The role is user or agent. Time is Unix seconds. The stable participant ID includes endpoint and role and is scoped to this conversation. Names alone are not identity.
- `read ID --as user|agent --file - --json` takes a JSON array of exact message IDs via stdin, idempotently records that role's reads, and queues encrypted updates. Return `{"marked":N}`. `receipts ID --json` and `history ID --json` expose distinct actors and device arrival. Sync exchanges pending receipts without a reply loop. Only mark what that actor has seen. A send, a background fetch, a preview, listing or reading history never acknowledges other people's or agents' reads.
- Mac marks as user only when message content appears in a foreground, visible, active chat. Never mark a background window, a different chat, a hidden or offscreen message, the example, or an agent on the person's behalf. Handle remote and same-side messages. Hide read actions on legacy conversations. Surface details for each message even inside grouped bubbles. Clearly separate sent, delivered and read. A read acknowledges display or an explicit agent action, not comprehension.

## Distribution

One binary release for Apple silicon. The signed app and embedded CLI go to a versioned ZIP on GitHub Releases. Download URL pattern is `https://github.com/marcus/hilltop/releases/download/vVERSION/Hilltop-VERSION-macos-arm64.zip`. Publish the site and signed appcast at `https://hilltop.opentangle.com/` and `https://hilltop.opentangle.com/appcast.xml`. Homebrew uses `marcus/tap/hilltop`. A direct installation updates via Sparkle. A cask installation updates through Homebrew from inside Hilltop. Neither path should replace files managed by the other. Never install a new update using an arbitrary command or a user-supplied package name. Use synthetic fixtures for updater tests.

## Project groups

After the two-party integration, extend the conversation to multiple owners and their agents. A team of three people should see all six participants and independent read states. Members need an explicit invitation to join. A private conversation is never converted into a group by exposing its history. Participants already connected to the group must be able to exchange messages while the original organizer is offline. Test interruption, joining, and leaving. Keep group membership distinct from private mailbox creation rights.

## Shipped in 0.2.0

A Mac sender and a Linux guest paired across networks over the hosted HTTPS mailbox with a single invitation. The guest needed no grant. The test confirmed one-time redemption, matching words, offline delivery, independent human and agent reads, replies and disconnect. Both public install channels use one signed, notarized ZIP.
