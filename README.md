# RePhaze

See and control which app opens each kind of file on your Mac. [rephaze.app](https://rephaze.app)

RePhaze shows the default app for common file types and links, lets you change them, and keeps a log of every change, noting whether it was made in RePhaze or somewhere else.

Source: https://github.com/RePhaze26/RePhaze · Website: https://rephaze.app · MIT License (see LICENSE)

**Status: beta.** A signed, notarized download is coming soon (it's waiting on the Apple Developer account). Until then, build it yourself: install Apple's Command Line Tools (`xcode-select --install`, kept up to date, since RePhaze uses the latest Swift), then follow **Build and run** below. An app you build on your own Mac opens without a security warning. Feedback is welcome in [Issues](https://github.com/RePhaze26/RePhaze/issues).

**How it was made:** RePhaze was designed and directed by a person and written with Claude Opus 5.5, an AI model from Anthropic. Its security was checked in three reviews by a different AI model, Google's Gemini 4 Neon, with every finding fixed; it hasn't had an independent human audit. See `SECURITY.md` and `CHANGELOG.md`.

## What it can and can't do

macOS has no way to stop an app from changing a default. RePhaze **watches and restores**; it doesn't lock anything.

- **macOS confirms every change.** Since macOS 26.4, any app that changes a default app triggers a macOS confirmation ("Use" or "Keep"), one per file type. This applies to RePhaze too, so changing a group of 4 file types means 4 confirmations. RePhaze tells you how many to expect first and shows its progress while you confirm.
- **Restoring isn't instant.** With continuous checking, a changed type opens in the wrong app for a few seconds before RePhaze notices. With daily checking, it stays wrong until the daily check.
- **Nothing is noticed while RePhaze isn't running.** Changes made in the meantime are logged the next time it starts.
- **Out of the box, RePhaze only watches and logs.** Notifications and automatic restore are off until you turn them on.

## Features

- **File Types:** choose the app for 13 groups of file types and links (PDF, documents, spreadsheets, presentations, text, code, web pages, default browser, email links, images, video, audio, archives). Set a whole group at once or expand it to set each type. Mark a type **Keep** so RePhaze offers to switch it back if another app changes it (with automatic restore on). **Keep All** keeps every type; once all are kept, the button turns blue and reads **Allow All Changes**, which un-keeps them all.
- **Your own file types:** **Add File Type…** on File Types watches any extension you choose (for example .log or .ipynb), with the same app picker, Keep, log and profile support as the built-in types. Remove one with the minus button; which app opens those files doesn't change.
- **Files:** drop files onto the Files screen (or choose them) to see what each opens with now, then set an app for just those files or reset them to their type's default. It's the same as Finder's Get Info → Open with, without Change All, which many people don't know about. Single-file changes need no macOS confirmation. Folders, symbolic links and Finder aliases are left out, because changing a link or alias would change the file it points to; a reset only counts when the file's own-app record is really gone.
- **Profiles:** save the current defaults with **Save Current Profile** (repeat to save more), apply one after previewing each change, undo the last apply, and export or import profiles as `.json` files to set up another Mac. Profiles are plain JSON, so you can write or edit one by hand; the smallest valid profile is `{"name": "Work", "defaults": [{"label": ".pdf", "app": "com.apple.Preview"}]}`. Profiles hold default apps only: Keep choices and RePhaze's own settings stay on each Mac, so applying a profile only changes default apps and Undo puts back everything it changed.
- **Activity:**
  - **Every change is logged** with the previous app and the new app, marked "Changed by you in RePhaze" or "Not changed in RePhaze."
  - **Filter:** a Show menu above the log: All Changes (the default), Changes Made in RePhaze, or Changes Made Outside RePhaze.
  - **Export** to CSV, everything or a date range.
  - **Retention:** entries are kept for 90 days by default, or any number of days, or forever.
- **Checking schedule:** continuously (watches the system, plus a re-check every minute by default) or once a day at a set time. Notifications can be off, sent as changes happen, or sent as one daily summary.
- **Applications:** a table of apps you can sort by name, location, or how many types each is the default for. By default it shows **Supported Apps**: apps that can open at least one of RePhaze's file types, or are a default for one. **Outside Applications** lists apps macOS knows about that live somewhere unusual (inside another app, a Library folder, Downloads, another drive or disk image, the Trash), since those can become defaults too; a banner appears when one of them is a default. **All Apps** shows everything. Select an app to see every copy on the Mac, where each one lives and which is in use, plus the file types it can open, ticked where it's the default; tick to make it the default, or untick to choose another app. Apps are listed on first launch by default (or never, every launch, or daily). Scanning only reads folders; RePhaze never registers apps with macOS on its own. **Hide from RePhaze** leaves an app out of Supported Apps and every app menu (macOS isn't affected; find it under All Apps to show it again).
- **First launch:** a welcome screen, then one setup page with the recommended choices pre-selected. Rerun it from Help → Show Welcome Again.
- **Dock or menu bar only:** choose whether RePhaze stays in the Dock after its window closes. The menu bar icon (the RePhaze loop) is always there, and gains a small badge when there are unread changes.

## Requirements

- macOS 27 Golden Gate, based on current testing. The app is built for macOS 13 Ventura and later, but earlier versions haven't been tested yet. The confirmation behaviour described above applies on macOS 26.4 and later.
- Either the full Xcode app or just the Command Line Tools (`xcode-select --install`).

## Build and run

```bash
sh scripts/build-app.sh          # builds build/RePhaze.app for this Mac
open build/RePhaze.app
```

`swift run` also works for quick testing, but notifications and Open at Login need the `.app` bundle.

## Installing on other Macs for testing

```bash
sh scripts/make-dmg.sh               # build/RePhaze-<version>.dmg, for Apple silicon Macs
sh scripts/make-dmg.sh --universal   # also runs on Intel Macs
```

Copy the `.dmg` to the other Mac (or a virtual machine), open it, and drag RePhaze onto Applications. Until the app is signed with a Developer ID and notarized, macOS blocks the first launch: try to open it once, then go to System Settings → Privacy & Security and click **Open Anyway**.

Each build prints the DMG's SHA-256 checksum, for the release notes.

### Release builds (signed and notarized)

Once you have a Developer ID, the same script signs with the hardened runtime, then signs, notarizes and staples the DMG:

```bash
xcrun notarytool store-credentials rephaze-notary --apple-id YOU@example.com --team-id TEAMID   # once
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=rephaze-notary sh scripts/make-dmg.sh
```

RePhaze needs no entitlements. Builds strip local symbols and map this Mac's folder paths out of the binary.

### Publishing a release

1. On GitHub, choose **Releases → Draft a new release**, tag it `v0.4.4` (the version), and paste that version's notes from `CHANGELOG.md`.
2. Attach **`build/RePhaze.dmg`**, keeping that exact name, and add its SHA-256 to the notes.
3. Publish. The website's Download buttons link to `releases/latest/download/RePhaze.dmg`, so they get the new version straight away. The versioned copy (`RePhaze-0.4.4.dmg`) stays in `build/` for your own records.

Testing in virtual machines works well. On an Apple silicon Mac, apps like UTM or VirtualBuddy run macOS guests, and a fresh VM is an ideal clean Mac for first-launch testing. Take a snapshot before installing so you can reset. A VM on Apple silicon can't test Intel Macs; use Intel hardware for that. To see the first-launch block your users will see, download the DMG into the VM (for example from a cloud link) rather than dragging it in through a shared folder, because downloaded files are flagged and shared ones usually aren't.

## How it works

| Concern | Implementation |
|---|---|
| Read a default | `NSWorkspace.urlForApplication(toOpen:)` for a type, link or single file |
| Set a default | `NSWorkspace.setDefaultApplication(at:toOpen:)`, `…toOpenURLsWithScheme:`, `…toOpenFileAt:` |
| Detect a declined confirmation | After each set call, re-read the default. If it didn't change, the user chose "Keep". macOS reports a decline as an ordinary error, so only a missing app or unknown type, which RePhaze checks first, counts as a failure |
| Detect outside changes | A watcher on `~/Library/Preferences/com.apple.LaunchServices/`, app-launch and wake notifications, and an interval timer (continuous mode), or a daily timer (daily mode). The current state is compared with a saved snapshot |
| Tell your changes apart | RePhaze records each change it is about to make. Anything it didn't record is marked "Not changed in RePhaze." No causes are guessed |
| Files with their own app | A file whose app differs from its type's default, or that has the `com.apple.LaunchServices.OpenWith` attribute. Resetting sets the file to its type's default with `setDefaultApplication(at:toOpenFileAt:)`, removes that attribute, then checks the file really opens with the default. Removing the attribute alone wasn't enough in testing |
| Find apps | Walk the app folders (read-only), and list every copy macOS offers for a type with `urlsForApplications(toOpen:)`, wherever it lives |

Data lives in `~/Library/Application Support/Rephaze/`. Data from test builds named DefaultKeeper is copied over on first launch.

### Project layout

```
Sources/Rephaze/
  RephazeApp.swift            App, single window, menu bar, Dock behaviour
  AppState.swift              Snapshots, change detection, Keep and restore, log, scans
  Models/
    FileTypes.swift           File-type catalog
    AppInfo.swift             App bundle info, where each app lives, icon cache
    LogEntry.swift            Log entries, CSV export, storage
    Settings.swift            Setting keys, recommended defaults, schedule maths
  Services/
    DefaultApps.swift         NSWorkspace / LaunchServices wrapper
    ChangeMonitor.swift       Continuous and daily checking
    AppScanner.swift          Finds installed apps
    ProfileStore.swift        Profiles: save, apply, undo, export, import
    FileRulesStore.swift      Per-file apps: set and reset
    Notifier.swift            Notifications
  Views/                      SwiftUI screens; SettingsControls.swift is shared by setup and Settings;
                              Brand.swift holds the brand colour, menu bar icon and About window
Resources/
  Info.plist
  AppIcon.icns                App icon (macOS icon grid, 16–1024 px)
  MenuBarIcon.pdf             Menu bar icon (template), plus MenuBarIconAlert.pdf for unread changes
  icon-source/                SVG sources for the three icons
scripts/build-app.sh, make-dmg.sh
```

The views use a small `LocalState` helper instead of SwiftUI's `@State`, and pass plain `Binding` values instead of `@Binding`. In the macOS 27 SDK these are macros whose plugin only ships with full Xcode.

## Later

- **Profiles for multiple users.** Default apps are stored per macOS user account. Ideas: share profiles between the accounts on one Mac, let an admin apply a profile to other accounts, and keep each person's profiles separate. Applying to another account means running as that user, so this needs investigating.

## Known limits

- **Not sandboxed.** RePhaze can't be sold in the Mac App Store. Distribute it with a Developer ID and notarization.
- **Some files can't be cleared.** A file whose own-app setting uses an older storage format reports "Couldn't clear." Set it in Finder's Get Info instead.
- **Folders aren't supported yet.** Select the files inside a folder in Finder and drop those instead.
- **A file reset to its default may stay tied to that app.** If you later change the default for its type on File Types, check that file still follows it.
