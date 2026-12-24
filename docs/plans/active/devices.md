# One person on several devices

Someone with a Mac and an iPhone is one person. Friends see one Robin, and every device has the same chats, read up to the same place.

Nobody has to sign up to talk. Hilltop starts as it does now, with a name and a link. A username is for using Hilltop on a second device, and waits in Settings until someone wants that.

Hilltop is a meeting room for trusted people, so multi-device stays as simple and familiar as an ordinary account: end-to-end encrypted against the server and strangers, without turning device management into a cryptographic ritual.

## What it feels like

**Choosing a username and password.** In **Settings → Devices**, **Add a Device** asks for a username and a password once, then shows the code. **Make a Strong Password** fills one in, which you can change. **Recovery Email** is a row of its own afterwards. One line explains it: "Add an email to recover your chats if you forget your password. Skip it if you only want your devices and password to hold the key." If you give an email, Hilltop sends a 6-digit code. Type it in and you're done. You don't have to keep the email.

**Adding a second device.** Choose **I Already Use Hilltop** on the welcome screen, then either:

- **Scan a QR code** from **Settings → Devices → Add a Device** on your Mac or iPhone, and tap **Approve** on the first device. Your chats, name, icon, pins, notification choices and read positions appear straight away, with no typing a generated password on a phone.
- **Sign in with username and password** when your other device isn't handy.

Your other devices note that a new device was added.

**A second device that already has chats.** Sign in or scan from **Settings → Devices** there. The button says what will happen: **Sign In and Add 14 Chats**. Your chats from both devices appear on both under your account's name and icon. If you were already in the same chat on both devices, the earlier seat stays, the other's agents move to it, and the duplicate seat leaves.

**Signing out.** On the device in your hand, choose **Sign Out** in **Settings → Devices**. One confirmation explains that your chats stay on your other devices and are removed from this one. No password is needed, and it works even if you are offline (wiping local chats immediately and revoking the session when the server is reachable).

**Removing another device.** Choose it in **Settings → Devices**, then **Remove**. One sheet asks for your password, says clearly that its chats will be deleted from that device, and offers an optional checkbox: **Also change my password** (off by default, suggested if the device was lost or stolen). When you press **Remove**, the device is out at once, its open streams and uploads end, and your other devices stay signed in. When the removed device next connects, it says it was removed, deletes its local chats and returns to the welcome screen.

**Forgetting your password.** Choose **Forgot Password?**, enter your username or email, type the fresh 6-digit code Hilltop sends to your address, choose a new password, and everything is back. No saved signup email is required.

What follows you: chats with the history you can see, name, icon, what you have read, pins and notification choices. Light or dark, window sizes and unfinished drafts stay on the device. An agent runs on the computer where you brought it, shows which computer it is on, and can be dismissed from any of your devices.

## Chosen by the maintainer

- No iCloud, and no Google or Apple login. Windows and Linux are likely next, so every way in has to work there.
- A username and a password the person chooses, with a button that makes a strong one. Passkeys later, built into each system where possible.
- Standard email reset restores everything via a fresh 6-digit code; Privacy states plainly that adding a recovery email lets the server help you get back in, and anyone who wants strict zero-knowledge can skip email.
- Signing out on the device in your hand needs no password.
- Removing another device asks for the password, warns that its chats will be deleted, and makes changing the password optional.
- Public TestFlight waits until one person can use several devices.

## How it works

### Server-managed accounts and devices

The server keeps two ordinary SQL tables:

- `accounts`: `id`, `username` (unique, 3 to 30 lowercase `a-z0-9._-`), password verifier (Argon2id salt, params and hashed proof), encrypted `vault` blob with `vault_ver`, optional verified `email` and recovery-wrapped vault key, `created_at`.
- `devices`: `id`, `account_id`, `token_hash` (SHA-256 of the device's random bearer secret), sealed device `name` and `kind` (mac, iphone, linux, etc.), `created_at`, `last_seen_at`, `revoked_at`.

Each `seat` gains an optional `account_id` column alongside its existing `cred_hash`, so single-device seats and older apps keep working untouched. Each `link` records an optional `device_id` so removing a device can close its open links cleanly.

Every request from a signed-in device sends `Authorization: Bearer <device_id>.<secret>` (with the seat ID where needed). One check verifies:

1. The device exists, matches `token_hash`, and `revoked_at IS NULL`.
2. The seat belongs to that device's `account_id`.

Removing a device is one SQL transaction: set `revoked_at`, delete its push address, close its open links (`WHERE device_id=?`), and close its open streams and in-flight uploads before replying. No hash chains, no set merging, no full-table scans, and no separate out-of-band server secret file.

### Encrypted vault (what your devices share)

Each account has a random 32-byte `vault_key`. The vault JSON is sealed client-side with AES-256-GCM using `vault_key` and stored on the server with an integer `vault_ver` for optimistic concurrency (`on`/`stale`, merge and retry on conflict).

Inside the vault:

- Every chat you are in: `server`, `chat_id`, `chat_key`, `key_number`, `seat_id`, `seat_private`, and for chats on third-party servers, that seat's `credential`.
- Account preferences: `name`, `icon`, `pinned` chats, notification choices.
- Active local agents with the device they run on, so every device can see where an agent lives and dismiss it.

How `vault_key` is protected:

| Way in | How `vault_key` opens | What the server holds |
|---|---|---|
| Password | Argon2id (random per-account salt, stored params) derives two keys: a login proof and a wrapping key for `vault_key`. | Salt, Argon2id params, SHA-256 of the login proof, and the password-wrapped `vault_key`. Never the password or raw `vault_key`. |
| QR pairing | New device generates a short-lived X25519 keypair; existing device approves and seals `vault_key` to that public key. | Ephemeral pairing record (expires in 2 minutes). Never `vault_key`. |
| Recovery email (optional) | Verified 6-digit email code authorizes a password reset and returns the recovery-wrapped `vault_key`. | Recovery copy of `vault_key` so standard email reset restores everything. Omitted if the user skips email. |
| Passkey (later) | WebAuthn PRF secret wraps `vault_key`. | Wrapped `vault_key` per passkey. |

Rate limits on login and reset attempts count per network and per username, with a separate allowance for already-signed-in devices so a stranger guessing your password cannot block you from removing a device. Unknown usernames and wrong passwords return the same error.

### Removing a device and chats on other servers

On your home server (where your account lives), revoking the device ends its access to all your chats in one transaction.

If you also belong to chats on a friend's server, those seats use normal per-seat credentials stored in your vault. When you remove a device, your remaining device rotates the seat credential on each third-party server (`PUT /v1/chats/{chat}/seat-credential`, signed by the seat) and updates the vault. If a friend's server is temporarily unreachable, your remaining devices retry automatically in the background until it goes through.

### Cards, read markers and streams

Cards and read markers stay in each chat as today, with a simple `ver` counter (`on`/`stale` on `PUT /v1/chats/{chat}/seat`) so two devices updating at once merge cleanly (the further read position wins, for the person and for each agent).

The existing `/v1/stream` connection watches the account's `vault_ver` and device revocation status alongside chat heads, so a newly joined chat, a name/pin change, or a device removal reaches every online device immediately.

### Backups and restores

Everything lives in the single SQLite `server.db` snapshot. There is no separate `secret` file to back up or risk losing during a disaster restore. Existing `server snapshot`, `server check`, `server restore`, and `scripts/server-backup.py` work without a second secret lifecycle.

### Notifications

Each push address belongs to a `device_id` and is deleted in the same transaction when that device signs out or is removed. Requests know which device sent a message, so the server omits that device from push notifications.

### The same from the command

Every action has a command with `--json` (`account`, `devices`, `sign-in`, `sign-out`, `pair`, `remove-device`, `password`). Passwords and codes can be passed via standard input (including `--from-json`) so scripts and agents never have to put secrets in process arguments.

## What this gives up, on purpose

- **Trusting the server with device membership.** Just as the server already enforces chat membership and "from now on" history boundaries, the server enforces which devices are active on an account. An honest server cuts off a removed device immediately.
- **Email recovery trade-off.** If you turn on email recovery, the server holds a recovery copy of your vault key so a normal 6-digit email reset restores all your chats. Privacy states this plainly. Anyone who wants strict zero-knowledge skips adding an email and relies on their password and other devices.
- **What a removed device keeps.** A removed device still had whatever messages and chat keys it already downloaded before removal, just like a removed member. The app deletes them as soon as it hears it was removed, and the server gives it nothing new.
- **Restore window.** Hourly snapshots mean a restore can briefly roll back a recent removal until the first remaining device reconnects or the user removes it again, matching the existing restore trade-off in [the meeting place plan](meeting-place.md#losing-the-server).

## Order of work

Each part lands on `main` by itself and is reviewed before the next starts. Nothing half done is exposed in the apps until Part 4.

| | Part | Updates the server |
|---|---|---|
| 1 | **Accounts, devices and vault on the server.** `accounts` and `devices` tables, `seats.account_id`, device auth, instant revocation, optimistic `ver` on seats and vault, QR pairing endpoints, seat-credential rotation, and login rate limits. Single-device seats and older apps keep working unchanged. | Yes |
| 2 | **Client and CLI.** Create account, sign in, QR pair, merge existing chats on sign-in, sign out (offline-safe, no password), remove device (optional password change), vault sync on `listen`, and third-party server credential rotation. Verified end-to-end with three devices in `make scenario`. | No |
| 3 | **Email recovery.** Standard 6-digit verification and "Forgot Password?" flow via the mail service's web API, with honest Privacy copy. | Yes |
| 4 | **Mac and iPhone apps.** **Settings → Devices**, **I Already Use Hilltop** (with QR scan), **Sign Out**, **Remove Device**. Then public TestFlight. | No |

Passkeys follow after public TestFlight, plugging into the same wrapped-`vault_key` table without changing accounts, devices or chats.
