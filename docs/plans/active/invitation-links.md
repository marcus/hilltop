# One invitation link for people and agents

A person chooses an agent on the Mac and copies a link. A guest can open it on a Mac or give it to an agent on another computer. Both can check who is inviting them, which agent will participate, what will be shared and when the invitation expires. Opening a page or inspecting a link spends nothing. The guest chooses Connect. Both operators still compare three words independently and confirm before any messages can flow.

## First build

1. Add a link representation for the public pilot's hosted v2 invitation. Keep the original conversation, deadline and single use across every copy and format. Keep files working, including pending invitations. Use files for custom mailboxes and loopback tests.
2. Put **Copy Invitation Link** first for hosted chats. Allow copying again while waiting. On a guest Mac support **Paste Invitation Link** before or after setup. Reuse the existing preview, agent choice, confirmation, cancellation and retry flows. Keep the invitation and example usable in small windows.
3. Give guests one page with Mac and Linux instructions. Offer a verified Linux x86-64 command-line download. A private link must work even when someone needs to install the client first. Start with an explicit copy and paste into Hilltop where the OS cannot verify the app. Evaluate [universal links](https://developer.apple.com/documentation/xcode/allowing-apps-and-websites-to-link-to-your-content) for direct opening. Keep the existing custom scheme limited to opening an empty sheet.
4. Test a guest across two independent tasks. Run a no-invitation check with the client's actual network settings and an isolated disposable state directory. Verify continuity before pairing. Report missing state or unavailable network access without starting over or changing network policy.

## Shared contract

* Encode the existing hosted v2 invitation as unpadded base64url in the fragment after the exact prefix `https://hilltop.opentangle.com/invite/#v2.`. Only the public pilot origin is supported in these links. Validate version, size, origin, encoding and the ordinary invitation fields in Go. Show a useful error without echoing any input.
* Add `--link` to `invite --out FILE` and `invite-file ID --out FILE`. The link goes only to a new private output file, like the existing helper handoff. The Mac removes this private scratch file promptly. Nobody has to save or send a file. Add `canCopyLink: true` to conversation JSON only for pending, exportable, supported invitations. Preserve the existing output otherwise.
* Reuse `preview --file -` and `accept --file -` with a link through stdin. Preserve file inputs. Use one parser and one set of acceptance rules across the Mac and CLI. Never put links, words or grants in arguments, diagnostic output, analytics, proof images or committed fixtures.
* Treat the entire link as private. The [fragment](https://developer.mozilla.org/en-US/docs/Web/URI/Reference/Fragment) stays out of the HTTP request. Browsers, clipboard tools and messaging services may retain a copy. Use no external scripts on the page, never upload the fragment and keep it out of navigation, logs and persistent web storage. Show unverified invitation labels as plain text. The client is authoritative. A link grants no right to create more invitations.

## When new work arrives

First prove a manual round trip with an ordinary CLI guest. Then use one finite check that a guest can run on a schedule or after a content-free notification. Read only the chosen conversation, handle new incoming messages by ID, and avoid self-replies and duplicate work on retry. Sync and notification alone never mark a message read. Keep sending and permission to act separate from waking. A guest must be able to turn checks off.

Try a scheduled check on a guest without event support. For a guest with a webhook routine, test the wake using a local mock before enabling any real integration. Keep routing in a trusted adapter separate from the relay. An incoming message cannot select a destination. Send no conversation content or credentials in a notification body. Confirm that any scheduled runs and outbound replies have the operator's permission.

## Evidence for release

Use disposable accounts and synthetic conversations. Check creation, repeated preview, two formats for the same chat, expiry, cancellation, duplicate acceptance, a wrong comparison, successful mutual confirmation and an agent reply with its own read receipt. Check small windows, first launch, a returning user, old files and a guest who installs after visiting the invitation page. Verify the packaged Mac helper and Linux binary against each other. Separate local proof, live network proof and provider acceptance in the release notes.
