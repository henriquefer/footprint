# Footprint

See what really uses the space on your Mac, and delete it safely. For macOS 14 and later.

## What it shows

- **Real size.** The blocks that a file takes on the disk, not the size that Finder lists.
- **iCloud files.** Files that are only in the cloud take no space. Footprint never downloads them.
  You can also remove the local copy of a file and keep it in iCloud.
- **APFS clones and hard links.** Copies that share the same data.
- **Purgeable space and snapshots.** Space that macOS holds and frees by itself when it needs it.
- **External disks**, with their own Trash folders.
- **Leftovers.** Files of apps that are no longer installed, with a level of confidence and a reason.
- **Clean up.** Caches, developer data, Trash folders and large files, with what happens to each.

## Install

1. Open `Footprint-<version>.dmg`.
2. Drag Footprint to Applications.

The app is signed but not notarized, unless you build it with your own Developer ID. So macOS blocks
the first start:

- macOS 15 and later: open the app once, then go to **System Settings > Privacy & Security** and
  click **Open Anyway**.
- macOS 14: Control-click the app, choose **Open**, then **Open** again.

## Full Disk Access

macOS hides Mail, Messages, the Trash and other folders from apps. Without access, the sizes are too
low and some items are missing.

1. Turn on Footprint in **System Settings > Privacy & Security > Full Disk Access**. If it is not in
   the list, add it with the **+** button.
2. If macOS asks for folders (macOS 27.3 and later), allow the full disk and not only some folders.
3. If the message in Footprint stays, click **Reopen Footprint**, or quit the app and open it again.

An ad hoc signature gives each build its own identity. So after an update the switch can be on while
macOS refuses the new build. Then click **Reset Permission** in Footprint, or remove the entry with
the **-** button, and turn on the access again.

## Build

You need a Mac with Xcode or the Command Line Tools (Swift 6).

```sh
./scripts/make-dmg.sh      # dist/Footprint-<version>.dmg
./scripts/build-app.sh     # only dist/Footprint.app
swift test
```

Without Xcode, the app may run only on the kind of Mac that built it. The picture in the window of
the disk image needs Python 3.11 or later. Set `SIGN_IDENTITY` to sign
with your certificate, and `NOTARY_PROFILE` to notarize the disk image.

## Project

| Folder | Content |
| --- | --- |
| `Sources/FootprintCore` | Scanning, analysis and safety rules. No UI. Also builds on Linux. |
| `Sources/Footprint` | The macOS app. |
| `Tests` | Tests of the core. |
| `Packaging`, `scripts` | Icon, disk image and build. |

## Safety

- Nothing is deleted without your confirmation.
- Every deletion passes the same rules. They block system files, folders that macOS needs, disks, and
  single files inside apps and libraries.
- Footprint warns you first when an item syncs with iCloud or is in the usual folder of another cloud
  service, can be the only copy of your photos or a device backup, belongs to Apple, is shared by all
  users, or changed after the scan.
- Before a permanent deletion, Footprint looks for locked files, so that it does not stop halfway.
- When Footprint is not sure that an item is a leftover, it says so or does not list it.

A deletion can still remove data that you need. Read the list before you confirm, and keep a backup.

## Privacy

Footprint has no network code and no telemetry. It reads names, sizes and dates, and the information
of installed apps that it needs to find leftovers. Your data stays on your Mac.

## License

[MIT](LICENSE)
