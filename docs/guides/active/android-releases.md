# Android builds, releases and updates

The app for Android is released by itself, so it can fall behind without holding up the Mac.

## Release

When `main` holds what you want people to have:

```sh
make android-release
```

It does this:

1. Takes what is on `origin/main` into a separate folder, picks the version and raises `HILLTOP_ANDROID_BUILD`.
2. Builds `Hilltop-X.Y.Z.apk` for arm64, signs it with the Android key, checks its certificate fingerprint against `android_sha256` and signs what says that it is the newest. Meanwhile the tests run on GitHub.
3. Publishes: the GitHub release `android-vX.Y.Z`, `main`, the update, then the website.
4. Asks GitHub and the website for it, the way everyone else does.

Before step 3, a failure leaves nothing public. If it stops during step 3, run `scripts/android-release.py --resume X.Y.Z`. A published file is never replaced. Fix a bad release with another one.

`scripts/android-release.py --dry-run` does steps 1 and 2 with your own last commit and without GitHub.

**The version is the Mac’s**, as [on Linux](linux-releases.md#release) and [Windows](windows-releases.md#release), with a fourth number when that one is already out for Android. `HILLTOP_ANDROID_BUILD` in `everywhere/android/version.env` is Android’s `versionCode` and only ever rises.

It needs Java 21, the Android SDK and NDK from `everywhere/README.md`, pnpm, Go, Python, OpenSSL, `gh` signed in and the Mac’s [settings](distribution.md#settings).

## The key

Android ties `com.opentangle.hilltop` to its signing key for good. Lose that key and nobody who installed Hilltop can ever update it without uninstalling first.

Make the real key once, in private, and keep an offline backup:

```sh
openssl req -x509 -newkey rsa:4096 -noenc -days 10000 -subj '/CN=Hilltop' -keyout key.pem -out cert.pem
openssl x509 -in cert.pem -noout -fingerprint -sha256
```

Store `cat key.pem cert.pem | base64` in your keychain or encrypted store, never in this repository. Two entries in `~/.config/hilltop/release.json` point to it:

- `android_key`: a command that starts the one after it with that base64 key and certificate on its standard input, the way `arch_key` works for Linux. Nothing sensitive ever goes on a command line or in a log.
- `android_sha256`: the colon-separated SHA-256 certificate fingerprint (or a list of them, if Google Play App Signing is added later). The website serves it at `/.well-known/assetlinks.json` so `https` invitation links open straight into Hilltop, and `make android-release` refuses an APK signed by any other key.

## Updates

Hilltop looks at `newest.json` in the GitHub release `android`, which stays, when it opens and once a day. The file names the newest version, where its APK is and its SHA-256. It is signed with the Mac’s Sparkle key, whose public half the build puts into the app.

A newer APK is downloaded to the app’s cache, checked against its SHA-256 and offered as **Update ready** and **Restart to Update**. When someone presses it, Android asks once to allow Hilltop to install apps in Settings. Changing that permission can restart Hilltop on Android 11. If so, press **Restart** again. Android 10 and 11 ask for confirmation each time. If notifications are on, tap **Hilltop is updated** to open the app again. After the first update, Android 12 and later can install updates in the background when you leave the app. Hilltop skips that opportunity while you’re picking or transferring a file or sending a message. A background update posts no notification.

## Outside Google Play, and from 2027

Downloaded from a website, Android asks once to allow the browser to install apps before tapping **Install**.

**Android Developer Verification (checked 28 December 2026).** Google began enforcing developer verification on 30 September 2026 in Brazil, Indonesia, Singapore and Thailand, and expands it globally from January 2027 across certified Android 8 and later devices. To distribute `com.opentangle.hilltop` outside Google Play without extra blocks, register the package name and its signing certificate SHA-256 fingerprint in Google’s [Android Developer Console](https://developer.android.com/developer-verification) (one-time $25 fee and identity verification for a full distribution account, or a free limited account with device limits). Unverified APKs still install over ADB and through an advanced setup flow on the phone, but regular users are steered away from them.

## Google Play (later)

An app distributed through Google Play must not download or install APKs and must not declare `REQUEST_INSTALL_PACKAGES`. One switch turns both off at build time:

```sh
PLAY=1 FORMAT=aab VERSION=0.17.0 BUILD=5 everywhere/android/build.sh dist/android-play
```

With `PLAY=1`, Gradle omits `REQUEST_INSTALL_PACKAGES`, `UPDATE_PACKAGES_WITHOUT_USER_ACTION` and `UpdateReceiver` from the merged manifest, leaves the update key empty so the updater stays off, and Settings says that Google Play keeps Hilltop up to date.

Before the first Play release:

1. Create a Google Play Console account ($25 once). A new personal account must run a closed test with 12 testers for 14 days before production.
2. Enroll in Play App Signing (either uploading the existing signing key or letting Google hold the app signing key and using a separate upload key).
3. Add Play’s app signing certificate SHA-256 fingerprint to `android_sha256` in `~/.config/hilltop/release.json` and run `make publish-site` so `/.well-known/assetlinks.json` trusts both website and Play installs.

## Try it

Build two versions with a throwaway signing key, a test Ed25519 key in `UPDATE_KEY` and a local server in `NEWEST`, install the older APK in an emulator, and serve the newer APK and signed `newest.json` there (using `adb reverse` so `127.0.0.1` reaches your computer). `everywhere/README.md` covers starting an emulator.
