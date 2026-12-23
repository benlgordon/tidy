<!-- Public README. Internal development notes go in NOTES.md, which is not committed. -->
# Tidy

[![A cluttered Desktop on the left, the same Desktop sorted into Screenshots, Screen Recordings, Images and Documents folders on the right, with the Tidy icon in the middle](docs/poster.jpg)](https://tidy.here)

A tidy Desktop in one click. Tidy sorts your Desktop and Downloads into folders, names screenshots by what's in them and sends duplicates to the Trash. Everything runs on your computer, and Undo puts it all back.

Website and download: [tidy.here](https://tidy.here). This is the code for Tidy on Mac, and Tidy for Windows is free in the [Microsoft Store](https://apps.microsoft.com/detail/9NCNGH05XNVV), with its code at [benjilx/tidy-windows](https://github.com/benjilx/tidy-windows). Free and open source; if Tidy helps, a star on this repo helps other people find it.

## What it does

- **Tidy Desktop and Tidy Downloads.** Right-click Tidy in the menu bar (or in the Dock) and pick one: everything goes into folders by kind (Screenshots, Screen Recordings, Images, Documents, Spreadsheets, Presentations, Video, Audio, Archives, Installers, Code, Fonts, Other) and duplicates go to the Trash. On the Desktop the files fly into their folders and the icons line up; in Downloads, names that say nothing get real ones first. To also clear installers you already installed and zips you already unzipped, open the review window from the File menu.
- **Screenshots that name themselves.** "Screenshot 2026-12-01 at 9.41.22 AM" becomes "weekly-sync-summary 2026-12-01 at 9.41.22 AM", read from the picture on your computer. A card shows the name, and Name It Myself lets you type your own. A card in the top right shows each shot the moment you take it, with its new name; drag the picture anywhere or click it to see the file.
- **Downloads with real names.** Names that say nothing (`document (3).pdf`, `IMG_2775.PNG`, random ids) get a name from the file's own words. A name the file doesn't back up is never invented.
- **Tidy in the notch.** The naming card, notices with Undo and Tidy's questions come out of the notch, or the top middle of a screen without one. Drag a loose file from the Desktop or Downloads up to it and Tidy names it and puts it in its folder; drag a picture out of a web page and it's saved into its folder in Downloads. Rest the pointer on the notch for the last files Tidy handled, ready to drag out (scroll sideways for more), with the folders Tidy uses most underneath, one click from open, and a search button beside them that finds any file in your home folder by name.
- **Vacuum Seal into Zip.** Select files in Finder, right-click, Services, Vacuum Seal into Zip (or Seal in Tidy's menu). A clear bag closes over them, the air goes out, and they shrink into one zip that keeps the sealed bag as its icon. The files move to the Trash (Undo brings them back), or stay if you'd rather. Tidy's logo rests beside the notch. Settings › Notch turns any of it off.
- **Unseal.** Opens a zip again: the files come back beside it and the zip goes to the Trash. Unseal in Tidy's menu, Services › Unseal with Tidy, or a double-click if you switch that on in Settings › Vacuum Seal. Hold Option while dropping files on the notch to seal them from there.
- **One PDF.** Hold Shift while dropping pictures and PDFs on the notch and they become one PDF beside them, a page per picture. The files stay. One PDF in Tidy's menu does the same for what's selected in Finder.
- **Magnet.** A small magnet hangs under the notch's recent files. Click it, click a file in a Finder window, and every file of that kind in the folder comes along. Click a folder, another window, or the Trash to drop them (Shift-click a folder for one PDF of them instead). Escape or a click anywhere else puts it back.
- **Swish.** Select files in Finder and press ⌃⌘⌫, right-click and choose Services, Swish into Trash, or click Swish in Tidy's menu. Each one crumples into a paper ball and is shot into the Trash in the Dock. It's a real move to the Trash, and Undo puts the files back where they were. Settings › Swish turns the keys off.
- **Dust.** Files on the Desktop untouched for three months show a little dust, and the notch offers to sweep them into the Trash.
- **Shake.** Take a Finder window by its title bar and shake it: the loose files in that folder drop into their folders.
- **Leaf Blower.** Click Leaf Blower in Tidy's menu and sweep the pointer across the Desktop. The files in its way are blown into their folders; a click or Escape ends it.
- **Peel.** Shows the last tidy as a sheet. Lift the corner to see the folder as it was, and pull it most of the way off to put every file back.
- **Hourglass.** Hold Control while dropping a file on the notch and pick a time. The file is out of sight until then and comes back where it was. Bring Back in Tidy's menu returns it at once.
- **Weekly note.** Once a week the notch says what it would clear from Downloads (old installers, duplicates). Nothing goes until you click Clear.
- **Sorting as files arrive.** Optional: each new download moves into its folder once it finishes, with an Undo note.
- **Keep or Trash.** Review a cleanup as a deck of cards: ← trash, → keep, ⌫ undo, Space to look closer. Installers you already installed, zips you already unzipped and duplicates come marked.
- **Duplicates.** Exact copies, likely copies of files that live only in iCloud (downloaded and compared byte for byte before anything is trashed), and files already filed in the folder they would go to.
- **Tidy Storage.** Shows the space Tidy can clear safely from your Desktop and Downloads: duplicates, installers for apps you already have, zips you already unzipped and downloads that never finished, all ticked; big files you haven't opened in months are listed for you to pick. One button sends what's ticked to the Trash. Files that live only in iCloud take no space on your computer, so they never count toward the total.
- **Flip Through.** Browse a folder as index cards in a drawer; the front card rises with a full preview.
- **Finder windows.** Close duplicate Finder windows and merge the rest into one window with tabs.
- **Tidy Notes.** Files loose Apple Notes into folders like Work, Ideas, Recipes and Travel, or your own. Locked notes are left alone.
- **Finder tags** show as colored tabs, and you can drag a tag onto a file.

## Safety

- Nothing is deleted. What Tidy clears goes to the Trash.
- Every move, rename and trash is recorded in `~/Library/Application Support/Tidy/history.json`, and Undo reverses a whole tidy, Desktop icon positions included.
- Tidy only works inside the folder you chose. Folders already on your Desktop never move.
- The automatic switches (Name screenshots, Rename downloads, Sort new downloads, Tidy Desktop) only move and rename. They never trash, and they only touch files that arrive after you turn them on.
- One macOS setting changes: while screenshots are named with the card, Tidy turns off macOS's floating screenshot thumbnail (⇧⌘5 › Options › Show Floating Thumbnail), which holds each shot about 5 seconds before saving it. Turn off Settings › Screenshots › Show screenshots right away, or screenshot naming, and Tidy puts back what you had.
- A file dropped on the notch is only moved when it's loose on the Desktop, in Downloads or in your screenshot folder. A file inside a folder of your own is never pulled out of it, and folders stay where they are.
- For the notch, Tidy notices where the pointer is and when a file drag starts. It never reads keys and needs no extra permission.
- Nothing is uploaded. Screenshots and documents are read with Vision and Apple's on-device language model. The only thing Tidy fetches is the update check, and only when you choose Check for Updates or switch on automatic checks in Settings (off to start with): it asks tidy.here for the newest version, sending just Tidy's version in the request, and downloads signed updates from GitHub. No system profile, no identifier. Offline, everything else works the same.

## Requirements

macOS 14 Sonoma or later, on Apple silicon or Intel. Smarter names use Apple Intelligence on macOS 26 or later, and naming screenshots from the picture itself needs macOS 27; without it, Tidy names them from the words on screen. On macOS 14 and 15, buttons and panels use the standard look in place of Liquid Glass.

## Permissions

- **Desktop and Downloads access.** macOS asks the first time a feature reads them.
- **Control Finder** (Automation). For merging Finder windows, lining up Desktop icons, and knowing which files are selected when you use a tool on them.
- **Accessibility.** For merging Finder windows into tabs, and for finding icons on screen, such as the Trash in the Dock for Swish. Without it, windows are arranged in a grid and the paper ball drops off the bottom of the screen; the files still go to the Trash.
- **Control Notes** (Automation). Only for Tidy Notes.

## Install

Download the signed and notarized app from [tidy.here](https://tidy.here) or this repo's Releases, and drag it to Applications.

## Build from source

You need Xcode 26 or later (or its command line tools). The app it builds runs on macOS 14 and later.

```sh
scripts/build-app.sh              # builds a release and installs ~/Applications/Tidy.app
scripts/build-app.sh debug        # debug build
swift test --scratch-path ~/Library/Caches/tidy-mac-build
```

The build folder is `~/Library/Caches/tidy-mac-build`. Keep builds out of iCloud-synced folders such as Desktop and Documents: sync adds file data that makes code signing fail.

Local builds are signed ad hoc, so macOS asks for folder access and Accessibility again after each rebuild. To avoid that, make a self-signed code signing certificate in a keychain of its own and point the script at it with `TIDY_SIGN_IDENTITY`, `TIDY_SIGN_KEYCHAIN` and `TIDY_SIGN_PASSWORD_FILE` (a file holding that keychain's password).

## Trying it without touching your files

`scripts/make-demo-folder.py` builds a fake Downloads folder (big files are sparse, app names are invented). Point Tidy at it with environment variables:

```sh
python3 scripts/make-demo-folder.py /tmp/tidy-demo
open -n -a ~/Applications/Tidy.app \
  --env TIDY_DOWNLOADS=/tmp/tidy-demo/Downloads --env TIDY_SCREENSHOTS=/tmp/tidy-demo/Screenshots \
  --env TIDY_DESKTOP=/tmp/tidy-demo/Screenshots --env TIDY_APPS=/tmp/tidy-demo/Applications \
  --env TIDY_TRASH=/tmp/tidy-demo/Trash --env TIDY_SUPPORT=/tmp/tidy-demo/Support \
  --args --open-cleanup
```

These variables and launch flags work only in builds from source (`scripts/build-app.sh`); the released app ignores them. `TIDY_TRASH` replaces the real Trash with a folder and `TIDY_SUPPORT` keeps a separate Undo log and settings. `TIDY_FINDER_DEMO=1` and `TIDY_NOTES_DEMO=1` use made-up Finder windows and notes. `--name-test <files>` prints the names Tidy would give images without renaming anything.

## Releasing

`scripts/release.sh` builds, signs with a Developer ID (hardened runtime, `scripts/Tidy.entitlements`), notarizes and staples, and writes a disk image and a zip to `dist/`. It never touches the installed app.

Updates use [Sparkle](https://sparkle-project.org). The release script signs the zip with the update key and adds the release to the update feed (`appcast.xml` on tidy.here, written to `../tidy-site/appcast.xml` by default; `scripts/appcast.py`). The key's private half lives only in the releaser's login keychain (account `here.tidy.mac`); the public half is `scripts/sparkle-public-key.txt` and goes into the app's Info.plist. Make the key once:

```sh
~/Library/Caches/tidy-mac-build/artifacts/sparkle/Sparkle/bin/generate_keys --account here.tidy.mac
~/Library/Caches/tidy-mac-build/artifacts/sparkle/Sparkle/bin/generate_keys --account here.tidy.mac -p > scripts/sparkle-public-key.txt
```

Publish the GitHub release (tag `v<version>`, with `Tidy-<version>.zip`) before the site goes up with the new feed, so the feed never points at a missing download.

```sh
export TIDY_VERSION=1.0.0
export TIDY_DEVELOPER_ID="Developer ID Application: Your Name (TEAMID1234)"
export TIDY_NOTARY_PROFILE=tidy-notary   # made once with: xcrun notarytool store-credentials tidy-notary ...
scripts/release.sh --check               # checks the setup only
scripts/release.sh
```

## Project layout

- `Sources/TidyCore`: the rules, scanner, cleanup, duplicate checks, file names and Undo history. No UI, covered by tests.
- `Sources/Tidy`: the app.
  - `App`: launch, settings and state (`AppModel`), updates, the Dock tag, and `Dev.swift`, the test hooks that only builds from source have.
  - `Automatic`: the folder watchers behind the automatic switches.
  - `Naming`: reading screenshots and downloads and naming them (Vision and Apple's on-device model).
  - `Screenshots`: hearing a screenshot as it's taken, macOS's thumbnail, and drags out of it.
  - `Cleanup`: Tidy Desktop, Tidy Downloads, Tidy Storage and the review windows.
  - `Desktop`: lining up Desktop icons and the animation of files flying into folders.
  - `Finder`: merging Finder windows and Finder tags.
  - `Notes`: Tidy Notes.
  - `UI`: the menu, the card and notices, the welcome and Settings windows, and the brand marks.
- `Tests/TidyCoreTests`: tests for TidyCore.
- `scripts`: build, release, demo folder and app icon.

## Contributing

Issues and pull requests are welcome. Tidy is made by [Benji](https://x.com/benjix) on the side, so support and response times aren't promised.

## License

MIT, see [LICENSE](LICENSE). The license covers the code; the Tidy name and app icon belong to Ben Gordon and aren't licensed for use in other apps.
