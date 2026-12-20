# Changelog

All notable changes to RePhaze. Versions before 0.4.4 were private builds.

## 0.4.7 (build 29)

- **Signed and notarized.** Downloads are now signed with a Developer ID and notarized by Apple, so RePhaze opens like any other Mac app, without the Open Anyway steps. The app itself is unchanged from 0.4.6.
- Website, README and SECURITY.md updated to match.
- Build scripts: `make-dmg.sh` runs `build-app.sh` through `bash`, so it works even where the script isn't marked executable.

## 0.4.6 (build 28)

- **Distribution:** RePhaze is now released as a download (`RePhaze.dmg` on GitHub Releases) that isn't notarized by Apple, with steps for opening it, or you can build it yourself. It's a free demonstration project and isn't part of Apple's paid developer program.
- **Check for Updates** button at the bottom of the sidebar, showing the version you have. It opens the Install page on rephaze.app in your browser; RePhaze itself still never connects to the internet or checks anything on its own.

## 0.4.5 (build 27)

- **Apps that can't open a type are flagged.** macOS lets you choose any app for any file type, even one that can't read it, such as QuickTime Player for WebM video. RePhaze now checks which types each app says it opens:
  - App menus note apps that may not open a type, for example "QuickTime Player (may not open this type)" or "VLC (opens 5 of 6)".
  - Setting a whole group with an app that lists only some of its types asks first, and by default sets only the types the app lists.
  - Choosing an app for a type it doesn't list asks before going ahead, and the choice is logged.
  - File Types rows, the Applications page and the profile preview point out types whose app may not open them. In a profile, those rows start unticked.

## 0.4.4 (build 26)

First public beta, following three security reviews of the code by Google's Gemini 4 Neon (the app itself was written with Claude Opus 5.5).

- Locations are looked up again on every app scan and on Check Now, so a moved or re-linked app is always shown in the right place.
- Every path and file name shown or logged is cleaned (hidden and direction-changing characters removed, length capped).
- Profile Undo skips types whose earlier app has been uninstalled, and notes it in the log, instead of asking again forever.
- Release builds strip debug symbols and clean up after a failed notarization.

## 0.4.3

- Where an app lives is worked out from its real path, so links can't make it look like it's in Applications. Built-in apps that live in macOS's "cryptex" area (such as Safari) are recognised as part of macOS.
- Detects when a different copy of the same app takes over as the default, and explains how to fix it.
- Wider clean-up of text from other apps; profile and file names cleaned.
- Restores re-check your settings before each type, and prefer the copy in Applications.
- An app you pick is registered only after you confirm, and the warning for never-opened apps appears in every app picker.
- Release builds notarize and staple the app as well as the disk image.

## 0.4.2

- The RePhaze brand: new app icon, menu bar icon, brand blue and About window.

## 0.4.0

- Files page: folders, links and aliases are left out with an explanation, and each file is re-checked before it's changed.
- RePhaze's own data folder is private to your user account, and damaged files are kept aside rather than lost.
- Warning before choosing an app that has never been opened, or that lives somewhere unusual.
- Signed and notarized release builds.

## 0.3.6 – 0.3.9

- New: the Applications page shows where each app lives, and flags copies in unusual places such as Downloads or another drive.
- Profiles hold default apps only, and the preview shows the real installed app.
- Automatic restores run in one queue, with limits so nothing can flood the log or notifications.
- Text from other apps is cleaned; the CSV export can't be read as spreadsheet formulas.
- Removed app registration features.
