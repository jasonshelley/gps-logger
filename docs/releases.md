# Releases: building on GitHub, installing on the phone

GitHub Actions ([build.yml](../.github/workflows/build.yml)) builds the logger firmware and The Big League app on every pull request and every push to `main`. The firmware is bundled inside the app, so one download carries both.

| Event | What happens |
| --- | --- |
| Pull request opened or updated | Tests, builds, then a **beta** pre-release named like `0.1.0-pr7-b123` |
| Push or merge to `main` | Tests, builds, then a **stable** release named like `0.1.0-b124` |
| Pull request closed | That PR's beta releases and tags are deleted |

Each release holds the APK, `firmware.bin`, `firmware.sig` (its signature) and `firmware.json` (the firmware's git version, build number, size, SHA-256 and signature). The app carries the same three firmware files inside it. Nothing is released if a test fails or if the signing key secret is missing.

Version codes are `100 + the workflow run number`, so every build is newer than the one before. The version name and the release tag are the same string, and the app reads the build number from the end of the tag to tell whether an update is waiting.

## One-off setup at home: the signing key

Android only installs an update signed with the same key as the app already on the phone. The phone's copy of The Big League was built on the PC and signed with the PC's Android debug key, so the Actions builds use that same key. That way updates install over the top and keep every trip.

On the PC, in PowerShell:

1. Copy the key to the clipboard as text:
   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("$env:USERPROFILE\.android\debug.keystore")) | Set-Clipboard
   ```
2. On GitHub, open the repo's **Settings > Secrets and variables > Actions**. Add a **secret** named `CATCHLOG_KEYSTORE_BASE64` and paste the clipboard into it.
3. Print the key's fingerprint:
   ```powershell
   C:\src\tools\jdk17\bin\keytool.exe -list -v -keystore "$env:USERPROFILE\.android\debug.keystore" -storepass android -alias androiddebugkey
   ```
   Copy the `SHA256:` line's value. On the same GitHub page, open the **Variables** tab and add a **variable** named `CATCHLOG_CERT_SHA256` with that value. Every build checks its signature against it, so a wrong key fails the build instead of producing an APK the phone refuses.
4. Back up `debug.keystore` somewhere outside the PC and GitHub, such as a password manager. GitHub secrets can't be read back. If this file is lost, the next app update means uninstalling, which deletes the app's data.

The debug key's passwords are Android's standard ones (`android`), so no password secrets are needed. If you ever switch to a key with its own passwords, add `CATCHLOG_STORE_PASSWORD`, `CATCHLOG_KEY_ALIAS` and `CATCHLOG_KEY_PASSWORD` secrets.

## App updates

The app updates itself from this repo's GitHub Releases ([app_update.dart](../app/lib/update/app_update.dart), [AppInstaller.kt](../app/android/app/src/main/kotlin/au/shelley/catch_log/AppInstaller.kt)). Obtainium isn't needed any more.

| Part | How it works |
| --- | --- |
| Finding updates | When the app opens, or comes back on screen, at most every hour, it reads the repo's releases from the GitHub API (no login: the repo is public). Settings > **App updates** > **Check now** asks at any time. A notice on the home screen says when one is ready. |
| Which release | The highest build number (the `-b<n>` at the end of the tag, which is also the APK's version code) newer than the installed app |
| Stable or beta | **Stable** looks only at releases from `main`. **Beta too** includes pull request pre-releases. Android can't install an older build, so after a beta you stay on it until a newer build comes out on your channel. |
| Download | The APK (arm64 only, about 52 MB). The app checks its size and its SHA-256 against the `digest` GitHub publishes for the asset. |
| Install | Android's PackageInstaller. The first time, Android asks you to allow The Big League to install apps (**Allow from this source**). After that, each update is one tap on Android's confirm screen. On Android 12 and later it may skip that screen once the app has installed itself. |
| Protection | Android refuses an APK signed with any key but the installed app's, so only builds signed with the key in the repo secrets install. |

Trips, settings and the kept logger firmware all survive an update. The new app brings the logger's firmware with it, which may be the version the logger already has.

### Two notices

Jason's rule (2026-12-29): two presses, one for the app and one for the logger, because the logger may not be about when the app updates. Both notices are at the top of the home screen (`lib/ui/update_notices.dart`), and each shows its progress, or what went wrong with **Try again**, in the same place.

1. **App update available**, **Update now**: downloads and installs the app. Android may ask to confirm.
2. **Logger update available**, **Update now**: shows once the app has synced with a logger whose firmware is older than what the app carries, while that logger is in reach. The app sends it, the logger restarts and tests itself, and the app looks in after about a minute to say whether it stayed.

## Two version numbers

The app and the logger each have their own, so an app update only comes with a logger update when the firmware has changed.

| | Number | Goes up |
| --- | --- | --- |
| App | Its version code, the `-b<n>` in the release tag | With every build |
| Logger | `build` in `firmware.json`, shown on the logger's Details page | Only when something the firmware is built from changes |

[tools/reuse_firmware.sh](../tools/reuse_firmware.sh) decides, at the start of each GitHub build. It finds the newest release already in the commit's history and compares `src`, `include`, `platformio.ini`, the partition table, the signing key and `tools/fw_version.py` with the commit that release's firmware was built from. If nothing changed, the new app carries the same signed files. If anything did, the firmware is built again and takes the number of that run. So the logger's numbers have gaps, and never go down.

- New firmware also gets a small release of its own, `firmware-<n>`. It stays when a pull request's betas are deleted, so later builds can find it. The app ignores these.
- Undoing a firmware change makes a new version, because the logger only takes higher numbers.
- When in doubt (no release found, a failed download, a squash merge that drops the history) it builds new firmware. That costs one logger update nobody needed.
- An app may meet a logger with older firmware for as long as the second notice waits, so the app has to keep working with it. New Bluetooth commands need a fallback ([ble-protocol.md](ble-protocol.md)).
- With several pull requests open, a beta from one that lacks another's firmware change carries lower-numbered firmware. The logger keeps the newer one.

### Switching from Obtainium

Install the first self-updating build with Obtainium one last time, then uninstall Obtainium. From then on, use Menu > **App updates**.

### If the updater ever breaks

Open the [releases page](https://github.com/jasonshelley/gps-logger/releases) in the phone's browser, download the newest `catch-log-*.apk`, and open it. It installs over the top and keeps your trips. The **Releases page** button on the App updates screen opens the same page.

## Firmware updates over Bluetooth

The logger takes new firmware from the app over Bluetooth (protocol: [ble-protocol.md](ble-protocol.md#firmware-updates)). What keeps it safe on a logger that's in use:

| Check | What it stops |
| --- | --- |
| Battery at least 3.7 V, or on USB | A brown-out half way through |
| Build number higher than the running one (the app can ask for an older one to roll back) | Someone nearby pushing an old build |
| ECDSA P-256 signature from the GitHub build, checked against the key built into the firmware | Anything that didn't come from your builds |
| The image's own header and checksum | A corrupted image |
| Written to the spare slot; the running firmware isn't touched | A failed or cancelled update leaving it broken |
| Self-test within 60 s of the first start (SD card mounted, GPS data arriving, Bluetooth up), at most 3 starts. A program frozen for 2 minutes restarts, which counts | A build that crashes, freezes, breaks logging or couldn't be updated again: the logger goes back to the old firmware by itself |
| Both catch buttons held while turning on, for 3 s | A build that passes its self-test but misbehaves: boots the other slot by hand |

Before the logger goes in a closed box, update it **twice** with firmware on protocol version 6 or later. The spare slot holds what it ran before, and firmware older than that needs BOOT to sync, so going back to it would mean opening the box. An app update no longer always brings a logger update, so check on the logger's Details page that its version went up twice.

### In the app

Menu > **Logger firmware** shows the firmware the app carries and the one the logger runs. **Update** sends it (about a minute; keep the phone near the logger). **Go back** under *Earlier firmware* sends an older build the app kept, which is the only way past the no-downgrade check. After a sync, the done screen offers the update when the app carries a newer build. The app copies its database to `catch_log.db.v<old>.bak` before any schema upgrade, so a bad app release can't lose trips.

The logged data lives on the SD card, which updates never touch. The anglers and boot number live in NVS, which updates keep too.

### One-off setup: the firmware signing key

This key is separate from the app's. In **Git Bash** on the PC (it has `openssl`):

```bash
cd ~ && openssl ecparam -name prime256v1 -genkey -noout -out gps-logger-fw-signing.pem
clip < gps-logger-fw-signing.pem            # then add it as the secret CATCHLOG_FW_SIGNING_KEY
openssl ec -in gps-logger-fw-signing.pem -pubout   # this goes in keys/firmware-signing.pub.pem
```

The public half lives in the repo at `keys/firmware-signing.pub.pem`, and every firmware build carries it. Each GitHub build signs its image with the secret and checks the signature against the public key, so a mismatched secret fails the build. Back up the private key with the app keystore. If it's lost, the next update needs the cable again.

### One-off: the cable flash to the two-slot layout

Firmware before this change used one 3 MB slot (`huge_app.csv`). The two-slot table (`partitions_ota.csv`) has to go on by cable, once. With the logger on USB (COM3), in PowerShell in the repo:

```powershell
git fetch origin
git checkout main      # once the firmware-update PR is merged
git pull
.\tools\pio.ps1 run -t upload
```

That writes the bootloader, the new partition table and the firmware. A firmware built by hand has build number 0, so the first update from the app replaces it. Every update after that comes from the app.

## Building by hand

Local builds work as before. `flutter build apk` without `CATCHLOG_KEYSTORE` signs with the machine's own debug key. Local builds carry no firmware: `app/assets/firmware/firmware.json` says `"version": null` and there's no `firmware.bin`. A hand-built app has version code 1, lower than any Actions build, so Android won't install it over one.
