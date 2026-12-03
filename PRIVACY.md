# Privacy

Leaf is a notes app for the Markdown files on your Mac and iPhone. It has no server, no accounts, no analytics and no advertising,
and it collects nothing about you.

## What Leaf keeps, and where

- **Your notes** are the Markdown and text files in the folders you choose. Leaf reads and writes them in place.
  Pictures, drawings and files you add to a note go into a hidden `.assets` folder next to it.
- **The first run** asks where your notes live. iCloud Drive or On This Mac makes a folder called Leaf in iCloud Drive or
  in Documents, with a short welcome note in it. Choose a Folder uses a folder you already have, as it is. On the
  iPhone, Keep Notes on This iPhone uses Leaf's own folder, On My iPhone > Leaf in the Files app.
- **The folders you open** are remembered in Leaf's preferences, by their place on your Mac and a bookmark that finds
  them again if they move.
- **Recent files, the note open last, the window and your settings** (typeface, text size, what the sidebar shows) are
  kept in Leaf's preferences, `~/Library/Preferences/com.irshath.Leaf.plist`.
- **The folders you hide, the reminders of notes you set, the places you chose last, and Home and Work** once you set
  them are kept in Leaf's preferences too. A reminder of a note is the note's place in your folders, its time and the
  place it reminds you at (a name and its coordinates). It is never written into the note.
- **A to-do's date, time and place** are part of the to-do. They are written into the note after its words, a place as
  a link to it in Apple Maps, so they go along with the note like everything else in it.
- **Earlier versions of your notes**, for version history, are plain copies of a note's text, taken as you write and
  kept for a year. **To-dos you add without a note** are a plain Markdown checklist, `To-dos.md`. **Text Leaf couldn't
  write** to a note, because its file was gone or couldn't be written, is kept, and Leaf tells you so you can copy it. All three
  are in `~/Library/Application Support/com.irshath.Leaf`.
- **The search index** of your notes' names and text, and the text of PDFs in your folders, is kept in
  `~/Library/Caches/com.irshath.Leaf`, so search is ready the moment Leaf opens. It is built on your Mac from your files
  and never leaves it. Leaf doesn't give your notes to Spotlight.
- **Notifications** of reminders and to-dos are scheduled by macOS on your Mac. Their text is the note's name or the
  to-do, the time, and the note's first points or the to-do's notes. Leaf asks whether it may send notifications when
  you set your first reminder, and you can turn them off in System Settings. On the iPhone, iOS schedules them the same
  way.
- **Your location.** When you use Current Location for a reminder's or a to-do's place, Leaf asks macOS once where you
  are, to name the place, and keeps only the place you chose. macOS asks you first whether Leaf may know it. A Mac
  doesn't watch places, so Leaf never follows where you go. On the iPhone, a reminder at a place is a notification iOS
  shows when you arrive or leave: iOS watches the place, and Leaf isn't told where you are.
- **The camera**, on the iPhone, takes the photos and scans you add to a note, which go into its `.assets` folder. iOS
  asks you first whether Leaf may use it.
- **On the iPhone**, what the Mac keeps in `~/Library` (preferences, versions, the search index) is in Leaf's own
  storage on the iPhone instead.
- **Quick Look and Finder thumbnails** of notes come from two small extensions inside Leaf, which read only the note
  being shown.
- **The `leaf` command** in Terminal opens notes in Leaf on your Mac. Install Command Line Tool puts a link to it in
  `/usr/local/bin`, after macOS asks for an administrator's password.
- **Import from Apple Notes** reads only the Markdown export you pick, and writes the notes into the folder you choose.

## What is sent, and to whom

- **Nothing of yours, with one exception you start.** Searching for a place for a reminder or a to-do asks Apple Maps
  with the words you type, as the Maps app does. Current Location asks it for the address of where you are, and the small
  map of a chosen place loads from it. Leaf has no other code
  that connects to the internet. Pictures in notes that point to a web address are not downloaded. Leaf shows the
  address instead.
- When you click a web link in a note, your browser opens it.
- If your notes are in iCloud Drive, Apple syncs them as it syncs every other file there, under
  [Apple's privacy policy](https://www.apple.com/legal/privacy/). Leaf asks macOS or iOS to download notes that aren't
  on the device yet, so it can show and search them. Leaf itself stores nothing in iCloud.

## Removing it all

Deleting Leaf from Applications leaves its preferences, its caches and its folder in Application Support, at the paths
above, until you delete them too. Remove `/usr/local/bin/leaf` if you installed the command. Your notes are your files
and stay where they are. Deleting Leaf from an iPhone removes all it keeps, and with it the notes in On My iPhone > Leaf;
notes in iCloud Drive or another folder stay.

## This website

leaf.irshath.com sets no cookies and runs no analytics. Cloudflare serves it, and like any web host it sees the
requests your browser makes.

## Questions

<!-- TODO(owner): add the contact email for privacy questions here, and on Site/privacy.html if it gets one. -->
TODO: contact email for privacy questions.

Leaf is a fork of [Notebook](https://github.com/lukaskaibel/notebook) by Lukas Kaibel, licensed under the GNU GPL
version 3. Questions about Leaf go to Leaf's author, not to Notebook's.
