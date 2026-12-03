# Leaf

A calm, fast, native Markdown notes app for the Mac and iPhone. Your notes are plain `.md` files in folders you
choose, and any other app can open them.

Markdown renders as you type, and its marks show only around the cursor. ⌘P goes to any note, ⌘K runs any command, and
⌥⌘F searches inside every note.

## Install

Leaf needs macOS 27.

1. Download `Leaf-1.0.dmg` and open it.
2. Drag **Leaf** onto **Applications**.
3. Open Leaf from Applications. Leaf isn't notarized by Apple, so macOS stops it the first time with "“Leaf” Not
   Opened". Click **Done**, not **Move to Trash**.
4. Open **System Settings** > **Privacy & Security** and scroll to **Security**. Next to "“Leaf” was blocked to protect
   your Mac.", click **Open Anyway**, and confirm with your password or Touch ID.

macOS remembers the choice, and Leaf opens normally after that.

To check the download, compare its SHA-256 with the one published next to it: `shasum -a 256 Leaf-1.0.dmg`.

## Open notes from Terminal

Choose **Leaf** > **Install Command Line Tool…** to add the `leaf` command to `/usr/local/bin`. macOS asks for an
administrator's password if that folder needs one. The command opens notes and folders in Leaf and returns at once:

```sh
leaf                    # bring Leaf to the front
leaf notes/today.md     # open a note; a missing .md file is created first
leaf -n draft.md        # open a note in a window of its own
leaf ~/notes            # add the folder to the sidebar
leaf --help
```

## Keep notes in iCloud

Leaf works on any folder, so a folder in iCloud Drive syncs your notes to your other Macs as iCloud syncs any file.
On the first run, choose **iCloud Drive** and Leaf makes a Leaf folder there. If iCloud Drive is off, turn it on in
System Settings under your name, then iCloud. Leaf downloads notes that aren't on the Mac yet when you open or search
them.

## iPhone

Leaf runs on the iPhone too, built from source onto your own phone. You need Xcode 27 and iOS 27.

1. In Xcode, open **Settings** > **Accounts** and add your Apple ID, once. A free account is enough.
2. Connect the iPhone with a cable, unlock it, and trust the Mac.
3. Run `Tools/build-ios.sh`. It builds Leaf, signs it with your Apple ID and installs it.
4. The first time, the iPhone won't open Leaf until you trust it: in **Settings** > **General** > **VPN & Device
   Management**, tap your Apple ID, then **Trust**.

With a free account, iOS stops opening Leaf after 7 days. Run `Tools/build-ios.sh` again and it opens for another 7.

To have the same notes on the Mac and the iPhone, choose the folder the Mac uses in iCloud Drive when Leaf first opens
on the iPhone, or later with **Open Folder** in Leaf's Settings, from **⋯** on its first screen. iCloud Drive moves
the files between them; Leaf sends nothing itself.

## Build from source

You need Xcode 27. `Tools/build.sh` builds Leaf and installs it in `/Applications`. `Tools/release.sh` builds the disk
image in `build/release`.

## License

Leaf is free software under the [GNU General Public License, version 3](LICENSE). It is a modified version of
[Notebook](https://github.com/lukaskaibel/notebook) by Lukas Kaibel, which is under the same license.
