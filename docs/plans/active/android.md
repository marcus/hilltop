# Hilltop for Android

28 December 2026. The maintainer asked for the full Android app. [Hilltop everywhere else](everywhere.md) says why it uses the screens that Linux and Windows have, inside a small Kotlin shell of our own. This page says what is built, by which part, and what "finished" means.

## What it is

What a person can do on an iPhone, they can do here. The iPhone app settles layout, words and order. Android settles manners: its back gesture, keyboard, share sheet, photo picker, text sizes, notifications and dark theme.

It isn't called finished until someone has used it on a real phone. Until then it works in an emulator, and we say so.

## Parts

| Part | Where | What it brings |
|---|---|---|
| **Shell** | `everywhere/android`, `everywhere/*.go` | A Kotlin app with one web view and our Go client in the same process. The page loads from the app, never from the network. The seam is `ui/src/lib/hilltop.ts`: the same names, another way of calling them. No Wails on Android |
| **Phone screens** | `everywhere/ui` | One column at a time, made for a thumb: the list, a chat, a thread, sheets instead of popovers, holding a message for its menu, swiping to reply, a message box that stays above the keyboard |
| **Push** | `internal/meet` | The server tells Google that something happened and nothing else, as it does with Apple. The phone fetches and opens the words itself with `push wake` |
| **At home on the phone** | `everywhere/android` | Notifications grouped by chat with **Reply** and **Mark as Read**, **Join** and **Ignore**, links that open the app, sharing into and out of Hilltop, photos, camera and files, Mark Up by finger |
| **Out** | `everywhere/android`, `site`, `scripts` | A signed app, one command to release it, its update, the join page and the guides |

The first three are built side by side. The last two come once a chat can be read and answered in the emulator.

## Decided

- **Android 10 and later** (API 29), built for the newest. arm64 is what phones have. x86-64 is for emulators.
- **The app is `com.opentangle.hilltop`.**
- **No chat rule in Kotlin or TypeScript.** What the screens need and the command can't say, the command learns.
- **The Go side of the desktop app that isn't about Wails is shared**, not copied: files, waiting files, marks.
- **One process, one profile.** A notification may wake the app without its screen, so nothing may depend on the web view being there, and starting twice must do no harm.
- **Linux and Windows stay as they are.** Their checks pass after every change, and a phone layout never shows on a desktop with a wide window.
- **A screen that falls short on a real phone after one round is drawn in Compose,** and only that one.

## Google push (checked 28 December 2026)

Read today: [FCM HTTP v1 `projects.messages.send`](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages/send), [Message and `AndroidConfig`](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages), [FCM `ErrorCode`](https://firebase.google.com/docs/reference/fcm/rest/v1/ErrorCode), [Set and manage Android message priority](https://firebase.google.com/docs/cloud-messaging/android-message-priority), and [Migrate from `AndroidConfig` to `AndroidConfigV2`](https://firebase.google.com/docs/cloud-messaging/send/v2-api).

What differs from [Hilltop everywhere else](everywhere.md):

- **`AndroidConfigV2` is still a preview release.** Google marks `message.android_v2` (with `RemoteNotification`, `BackgroundSync`, the 20-second `onNotificationReceived` timeout and the 25% suppression limit) as Pre-GA and notes that both the timeout and suppression threshold may change before GA. So the server uses GA **FCM HTTP v1** (`message.android`) for now.
- **Data-only messages, no fallback text on the wire.** Unlike the preview `RemoteNotification` flow sketched in `everywhere.md`, HTTP v1 carries no `"New message"` notification block: alert pushes are data-only with `android.priority: "HIGH"` and `{"t": "<tag>"}`, and background pushes (read marks and deleted messages) are data-only with `android.priority: "NORMAL"` and `{"sync": "read"}` or `{"sync": "chat", "t": "<tag>"}`.
- **Shorter handler window, so use `WorkManager`.** Under HTTP v1, `onMessageReceived` gets only several seconds rather than 20. Google's priority guide recommends starting an expedited `WorkManager` job immediately for high-priority pushes (which gets a brief quota exemption right after a high-priority FCM wake) and a regular `WorkRequest` for normal-priority background pushes.
- **7-day deprioritization instead of a 25% fallback.** Under HTTP v1, Google Play services watches 7 days of high-priority data pushes per device and deprioritizes future ones to normal priority if a pattern of them does not show a user-visible notification. Moving to `AndroidConfigV2` once it reaches GA is a server-side change, as FCM translates `android_v2` automatically for older clients.

[Running a meeting place server](../../guides/active/meeting-server.md#push-notifications-optional) documents `HILLTOP_FCM_KEY`, and [the protocol guide](../../guides/active/meeting-protocol.md#push-notifications) documents what the Android shell does on each push.

## Decided by the maintainer

1. A Google project for push: yes. `opentangle-hilltop`, without billing.
2. Our website first, then Google Play.
3. A friend of theirs tries it on a real phone.

## Google Play (checked 28 December 2026)

- **Internal testing comes first.** Up to 100 people by email address, [available at once and before the app's setup is complete](https://support.google.com/googleplay/android-developer/answer/9845334). It also keeps an [old account without an app](https://support.google.com/googleplay/android-developer/answer/11605267) from being closed.
- **12 testers for 14 days** is only asked of [personal accounts made after 13 November 2023](https://support.google.com/googleplay/android-developer/answer/9859152).
- **Our own key,** so that the app from the website and the one from Play are the same to Android. New apps get a key made by Google unless we [change it](https://support.google.com/googleplay/android-developer/answer/9842756). Do that before the first internal release, with a separate key for uploads, and compare the fingerprints afterwards, also on Android 17.
- **The first bundle is uploaded by hand.** After that [the API](https://developers.google.com/android-publisher/edits) can do it.
- **Everyone else needs more from us.** Google asks a chat app for [terms people accept, a way to report messages and people, and a way to block someone](https://support.google.com/googleplay/android-developer/answer/9876937), and says nothing of private or encrypted chats. That goes against [what we add between people](../../../AGENTS.md), so the maintainer decides. It also needs a privacy page, a page about deleting an account, answers about data, and a chat for Google's reviewers.
- The words and pictures for the store are in `everywhere/android/play`.
