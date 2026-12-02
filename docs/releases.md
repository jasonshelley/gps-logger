# Releases: building on GitHub, installing on the phone

GitHub Actions ([build.yml](../.github/workflows/build.yml)) builds the logger firmware and the Catch Log app on every pull request and every push to `main`. The firmware is bundled inside the app, so one download carries both.

| Event | What happens |
| --- | --- |
| Pull request opened or updated | Tests, builds, then a **beta** pre-release named like `0.1.0-pr7-b123` |
| Push or merge to `main` | Tests, builds, then a **stable** release named like `0.1.0-b124` |
| Pull request closed | That PR's beta releases and tags are deleted |

Each release holds the APK, `firmware.bin` and `firmware.json` (the firmware's git version, size and SHA-256). Nothing is released if a test fails or if the signing key secret is missing.

Version codes are `100 + the workflow run number`, so every build is newer than the one before. The version name and the release tag are the same string, which is how Obtainium tells whether an update is waiting.

## One-off setup at home: the signing key

Android only installs an update signed with the same key as the app already on the phone. The phone's Catch Log was built on the PC and signed with the PC's Android debug key, so the Actions builds use that same key. That way updates install over the top and keep every trip.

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

## One-off setup on the phone: Obtainium

1. Install [Obtainium](https://github.com/ImranR98/Obtainium) from its GitHub releases page or F-Droid.
2. **Add app**, source URL `https://github.com/jasonshelley/gps-logger`.
3. Turn on **Include prereleases**, so betas show up.
4. Set **Filter APKs by regular expression** to `catch-log-.*\.apk`.
5. Allow Obtainium to install apps when Android asks.

Obtainium then checks for new releases and installs them with one tap. Android asks for a confirmation on each install.

## Building by hand

Local builds work as before. `flutter build apk` without `CATCHLOG_KEYSTORE` signs with the machine's own debug key. Local builds carry no firmware: `app/assets/firmware/firmware.json` says `"version": null` and there's no `firmware.bin`. A hand-built app has version code 1, lower than any Actions build, so Android won't install it over one.
