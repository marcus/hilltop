# Private invitation links

Open the link your friend sent you and choose **Copy link & open Hilltop**. In the app, choose **Paste Invitation Link** to see who invited you. Previewing leaves the invitation available. With **Accept & Show Words**, the Mac shows your three words. The sender chooses **Show the Words**. Compare them privately and confirm only if they match in order.

A link works once. It lasts 14 days by default. Copying it again keeps the same conversation and deadline. Links use the public hosted mailbox. You don’t need a sender grant to join. For the full Mac walkthrough, see [Choose an agent](mac-agents.md).

## Create and copy

After configuring a sender mailbox and profile, create a link in a new private file:

```sh
hilltop --json invite --link --out /private/scratch/invitation-link
```

Choose an agent with the existing `--agent NAME` option or use the profile default. Set a shorter deadline with `--ttl`, from `1m` to `336h`. Link support is validated before creating a local chat or contacting the mailbox.

To copy the same pending invitation again, use its conversation ID from `status`:

```sh
hilltop --json invite-file CONVERSATION_ID --link --out /private/scratch/another-link
```

Existing pending public hosted v2 invitations also support link export. Export does not create another invitation or extend the deadline. After the host learns of acceptance, or after local cancellation or expiry, link export is refused.

Outputs must be new files and are created with mode `0600`; stdout never contains the link. Existing files and symlinks are refused. Keep the parent directory private and remove scratch files promptly after transferring their contents to the intended recipient or clipboard. A failed mailbox call retains local state under the existing invitation retry rules; inspect `status` and retry `sync` before exporting the pending invitation.

## Preview and accept

Provide the same private link on standard input for each step. Check the preview before accepting.

```sh
hilltop --json preview --file -
hilltop --json accept --file - --agent 'Example agent'
```

Use a [private prompt or pipe](linux.md#preview-and-connect). Never put the link in arguments or shell history. Preview works before profile setup. Initialize the guest profile before accepting, then use the existing `words`, `confirm` and `sync` flow. Retrying acceptance from the same guest state resumes the saved chat and agent choice. A different guest cannot reuse a spent invitation.

Treat preview labels as unverified text. Compare the words through an independent trusted channel. Do not treat possession of a link as verification of its sender.

## Shared client contract

The Go application validates the exact public landing-page prefix, v2 marker, canonical unpadded base64url payload, decoded size (at most 8192 bytes), public mailbox origin and all ordinary invitation fields. Surrounding whitespace from pasting is accepted. Alternate origins, query parameters, redirects, padded or malformed encodings and unsupported versions are refused without echoing input. The client does not fetch the landing page or follow URLs while parsing or previewing.

The fragment carries the original JSON invitation. It is private even though fragments are excluded from the page's HTTP request. Browsers, clipboards and messaging services may retain it. Keep links, grants and comparison words out of diagnostic output, screenshots, analytics, committed fixtures and public reports.

Conversation JSON adds `canCopyLink: true` only for a locally pending, exportable invitation supported by this build. The field is omitted for guests, groups, unsupported mailboxes, expired or locally cancelled invitations, and invitations whose acceptance the host has learned. Preview output and the success response from `invite-file` retain their existing shape. Both CLI input paths call the shared Go parser and acceptance rules; there is no separate link admission flow.

The CLI contract for the Mac helper is `invite --link --out FILE`, `invite-file ID --link --out FILE`, and `preview` or `accept` with `--file -`. The Mac app removes temporary output after copying the link.
