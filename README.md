# RePhaze

See and control which app opens each kind of file on your Mac.

RePhaze shows the default app for common file types and links, lets you change them, and keeps a log of every change, noting whether it was made in RePhaze or somewhere else.

**Website:** [rephaze.app](https://rephaze.app) · **License:** MIT (see `LICENSE`) · **Security:** see `SECURITY.md`

**Status: beta, demonstration project.** Download `RePhaze.dmg` from the [latest release](https://github.com/RePhaze26/RePhaze/releases/latest), or [build it yourself](#build-it-yourself). Feedback is welcome in [Issues](https://github.com/RePhaze26/RePhaze/issues).

## Installing the download

RePhaze isn't notarized by Apple. Notarization requires membership in Apple's paid developer program, and RePhaze is a free demonstration project that isn't distributed through it. macOS will ask you to confirm the first time you open it:

1. Download `RePhaze.dmg` from the [latest release](https://github.com/RePhaze26/RePhaze/releases/latest). Optionally check it: `shasum -a 256 ~/Downloads/RePhaze.dmg` should match the SHA-256 in the release notes.
2. Open the disk image and drag RePhaze to Applications.
3. Open RePhaze. macOS says it can't check it for malicious software; click **Done**.
4. Go to **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to the message about RePhaze (available for about an hour). Confirm and enter your password if asked.

After that it opens normally. A new version may need step 4 once more. If you'd rather not override the warning, build it yourself: an app built on your own Mac opens without it.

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

- macOS 27 Golden Gate, based on current testing. RePhaze is built for macOS 13 Ventura and later, but earlier versions haven't been tested yet. If you try one, please say how it went in [Issues](https://github.com/RePhaze26/RePhaze/issues). The confirmation behaviour described above applies on macOS 26.4 and later.

## Build it yourself

You need Apple's developer tools: either Xcode or just the free Command Line Tools (`xcode-select --install`). Keep them up to date, since RePhaze uses the latest Swift.

```bash
git clone https://github.com/RePhaze26/RePhaze.git
cd RePhaze
sh scripts/build-app.sh          # builds build/RePhaze.app
open build/RePhaze.app
```

Or download the code with **Code → Download ZIP** and run the same build command inside the unzipped folder. Drag `build/RePhaze.app` to your Applications folder to keep it. An app you build on your own Mac opens without a security warning.

`swift run` also works for a quick look, but notifications and Open at Login need the `.app` bundle.

## Known limitations

- **Not in the Mac App Store.** Changing default apps and watching for outside changes needs access that the App Store's sandbox doesn't allow, so RePhaze is distributed directly.
- **Some files can't be cleared.** A file whose own-app setting uses an older storage format reports "Couldn't clear." Set it in Finder's Get Info instead.
- **Folders aren't supported yet.** Select the files inside a folder in Finder and drop those instead.
- **A file reset to its default may stay tied to that app.** If you later change the default for its type on File Types, check that the file still follows it.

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

RePhaze keeps its data in `~/Library/Application Support/Rephaze/` and makes no network connections.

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

## Feedback and contributing

Bug reports and ideas are welcome in [Issues](https://github.com/RePhaze26/RePhaze/issues). Please report security problems privately, as described in `SECURITY.md`. Pull requests are welcome too; for anything large, open an issue first so we can talk it through.

## License

MIT. See `LICENSE`.
