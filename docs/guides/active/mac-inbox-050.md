# Mac inbox verification for 0.5.0

The Mac adapter follows the common inbox contract from base `3053d31`. The helper owns labels, activity, unread counts, membership, roster consent and individual receipts. The Mac owns safe form drafts, quote IDs, reading anchors, search and presentation.

## Focused verification

Run the Mac adapter checks with two jobs:

```sh
swift test --package-path mac --jobs 2 --filter 'InboxRedesignTests|GroupTests|InboxModelTests|ReceiptsAndInvitationsTests|InvitationLinkTests|UIStateStoreTests|HelperTests'
```

The builder's final run executed 84 tests, with four real-helper tests skipped and no failures. It compiled the app without warnings. No Go files changed; combined Go checks and packaged-helper verification belong to integration.

The tests cover optional old-helper fields, labels on stdin, preserving omitted label fields, one invitation after a failed reminder update, per-chat drafts and quote IDs across restart, safe form fields, reading anchors, recent activity, first human-unread selection, detail overlay read blocking, geometry-sensitive dwell, and quit/update protection for every saved field. Group checks cover the two-owner format, three owners with nine agents, fixed anchors, missing capability, unchanged legacy requests, duplicate owner labels, and separate local agent sends and read acknowledgements via participant IDs. The UI always composes as the human.

## Synthetic evidence

```sh
mac/.build/debug/Hilltop --render-proofs /path/to/proofs \
  --proof-only room-12 --proof-only full- --proof-only first-exchange \
  --proof-only roster-controls
```

Rendering uses a fresh private UI store and synthetic runner, ignoring helper and state overrides. It never activates the app, reads a real profile or clipboard, creates an invitation, invokes a helper, or marks messages read. The JSON result identifies synthetic rendering and zero helper processes. Repeat `--proof-only PREFIX` to keep reruns short.

| Scene prefix | Evidence |
|---|---|
| `full-waiting_for_peer` | Invitation reminder, one main action, More fallback, deadline, separated inbox sections at 780×540 and 980×680 |
| `full-awaiting_confirmation` | Private reminder separate from accepted names, words hidden until human reveal |
| `room-12-connected` | Three people and nine agents, duplicate names, participant speaker labels, preserved quoted draft and earlier reading position at both window sizes |
| `room-12-arrival-780` | Two synthetic arrivals through history leave the earlier position in place and show the new-message jump |
| `room-12-invited` | Complete owner-grouped fixed roster before consent; scroll reaches Join and Decline |
| `room-12-all-members` | All twelve participant entries, including duplicate owner and agent labels |
| `room-12-receipts` | Separate device delivery and individual reads in a bounded scrollable detail view |
| `roster-controls` | Original anchor plus optional additional agents for every selected owner |
| `first-exchange-780` | Setup instructions and editable suggestion without an automatic send |

Every scene has light and dark output. The app bundle uses the existing valley asset; a Swift-package development run uses the existing native hills drawing as fallback.

## Integration handoff

The Go builder must supply `chat-label` with stdin JSON, optional `localTitle`, `invitationFor`, `lastActivity`, `unreadCount` and `supportsAgentRosters`, ordered `agentRosters` input, and roster `ownerParticipant`. No extra response shape is required by Mac. Ordinary groups omit the extension. Missing capability blocks extended groups before a helper call.

Doc owns the single independent integration review, combined helper proof, release and landing. Verify the signed 0.4.1 app still exchanges ordinary direct messages with the integrated helper and that extended group negotiation, two-owner relay creation, consent and participant-specific agent checks work through the real Go implementation. The Mac builder used stub runners only. No live integrations or production actions were exercised.
