# MP3 Sorter

Swipe through a folder of music, one card per track, and fix the tags as
you go.

| Gesture | Key | What happens |
| --- | --- | --- |
| Swipe **right** | → / Enter | Save the tags on the card |
| Swipe **left** | ← | Skip — the file is not touched |
| Swipe **up** | ↑ | Save, then give the rest of **this album** (not the whole folder) its album, album artist, year, genre and cover — empty fields only, reviewed first when it's more than 12 tracks |
| | ↓ / Backspace | Bring back the last skipped track |
| | Space | Play / pause |
| | 1–9 | Pick a suggestion |
| | E | Show / hide the fields |
| | Ctrl+Z | Undo the last save (a whole batch at once) |

Each card plays the track (at medium volume, with a scrubber) so you can
hear what you are tagging. Under it are **suggestions** — what the file is
tagged as now, the **best guess** from everything the app can see, and
matches from MusicBrainz — and the **fields**, editable inline.

## Obvious tags from where the file is

A file in `Shinedown/2018 - Attention Attention/` with no artist tag is by
Shinedown, on *Attention Attention*, from 2018. The app reads that the way
you would, and fills **empty** fields from it — never one the file already
has, never one you've edited. Each filled field shows how sure it is
(`guess 71%`), and the field's counter opens **where it came from**: every
value any source offered, with its confidence and reasons, to pick from.
The fill threshold is a slider in Settings (default 60%).

What it looks at, offline first:

- **Folder names and roles.** Album folder in an artist folder, artist
  folder with album subfolders, disc folders (`CD 2`), year-led folders
  (`2018 - X`, `2012_babel`), genre shelves (`lofi/`), storage plumbing it
  should ignore (`Music`, `0_unsorted`, volume ids).
- **The other tracks.** What the rest of the album agrees on (a lone stray
  tag can't outvote the folder name), "every track is by X" → album artist,
  the artist folder's consensus spelling.
- **Clusters.** Loose files in one folder are split into albums by shared
  MusicBrainz album id, identical embedded cover, or album tag.
- **Filename patterns** across the folder (`01 Title`, `Artist - Title`,
  `Album - Title`), YouTube ids and sync-conflict copies stripped.
- **Sidecars:** `.cue` sheets, `.m3u`/`.m3u8` playlists (checked against
  the file's length), YouTube description text in Opus/Vorbis tags.
- **Embedded ids:** MusicBrainz album/track ids, ISRC.
- **Fuzzy names:** `Mumford and Sons` = `Mumford & Sons`, `The X` = `X`,
  accents, `(Remastered)` and `feat.` noise.

Then, only if switched on:

- **MusicBrainz discography matching.** For an album folder: find the
  artist, browse their release groups, rank by title, and fit the folder's
  files to each candidate tracklist by title, length and track number
  (an optimal one-to-one assignment, Hungarian algorithm). The card shows
  the match — *Attention Attention (2018) · 12 of 14 tracks · 87%* — with
  a review of what it would change.
- **Discogs**, the same way, with your own personal token, for albums
  MusicBrainz doesn't match well.
- **AcoustID** fingerprinting, with your own key: the phone decodes the
  first two minutes, the app computes the Chromaprint fingerprint itself
  (a Dart port, checked against libchromaprint), and sends only that and
  the duration. Used when a card's title or artist is still unsure.

Every source is scored for how reliable it is, and agreeing sources
combine (naive Bayes over an open set of values), so a value two
independent sources agree on beats one a single source is loud about.
Cover OCR is not included: it would mean on-device text recognition models
(tens of megabytes, or Google Play Services) for a weak signal; identical
embedded covers are used for clustering instead.

Version 1.0.13 and earlier were a different app (bulk renaming, duplicate
finding, bitrate reports). This replaces it.

## What it will not do to your files

The previous app left a phone library with missing covers and damaged
tags. Everything here is built against that:

- **Only fields you changed are written.** Re-writing a field with what it
  already says is not harmless: a genre of `Jazz/Blues/Rock` reads back as
  `Jazz`, and writing `Jazz` would lose the other two.
- **Every other tag survives.** MP3s are edited frame by frame
  (`lib/core/id3.dart`), so comments, lyrics, ReplayGain, iTunes and
  Windows Media frames are copied through byte for byte. The tag library's
  own writer was tested against a real file first and dropped the comment,
  the normalisation data and seven PRIV frames — which is why it is not
  used for MP3.
- **Covers are added, never replaced or dropped.** A track with no cover
  gets the folder's `cover.jpg`/`folder.jpg`, or the Cover Art Archive's
  for the chosen release. A write that would leave a file with fewer
  pictures than it had is refused.
- **Writes are atomic.** The file is copied next to itself, tagged, read
  back with a *different* parser to check the tags and covers landed and
  the audio length is unchanged, and only then renamed over the original.
  A crash at any point leaves the original as it was.
- **Undo is exact.** For MP3 the original tag block is kept and put back
  byte for byte — verified on a phone, the file after undo is identical to
  the file before the save.

Formats: MP3 (frame-level editor), **Opus and Ogg Vorbis** (comment-packet
editor: every other comment, its key spelling and the cover are kept, and
undo restores the original header pages byte for byte), FLAC, M4A, WAV
(tag library).

## Online, and offline

MusicBrainz (no key needed, data is CC0) is searched by title and artist,
then by title alone — many records are credited to a name the tags do not
use (`シートベルツ` rather than `The Seatbelts`). Candidates are ranked by
how close the recording's length is to the file's, and labelled by release
type: Official Release, Single, Live, Remix, Acoustic, Compilation,
Soundtrack.

**Online lookups are off until you switch them on** (the cloud button on
the card, or Settings). Requests are paced at just over one a second, as
MusicBrainz asks, with a User-Agent naming the app. Every successful response is cached on disk,
so a folder looked up once can be worked through again with no signal.
Offline, the card says so, offers a retry, and the filename and folder
suggestions still work.

**Last.fm genres**, **Discogs** and **AcoustID** are optional, each with
your own free key, in Settings.

## The album batch

Swiping up used to give the card's album to every waiting track in the
folder, so on the loose files of a whole collection it said **+102**. It
now reaches only the rest of the card's own album (its folder, or its
cluster among loose files), counts tracks by name (*ALBUM +6 tracks*),
fills empty fields only, keeps a track's different album unless you
switch on *Replace different values* in the review, asks first above 12
tracks, and undoes as one step.

## Progress

Progress through each folder is saved as you go, so closing the app half
way through four hundred tracks resumes where you were. The undo history
survives restarts too (the last 2,000 saves).

## Layout

```
lib/core/   pure Dart, no Flutter — all of it tested
  tags.dart        TagSet and Candidate
  id3.dart         frame-preserving ID3v2 editor
  tag_io.dart      atomic read/write/undo on real files
  guess.dart       tags from filenames and folder names
  ogg.dart         Ogg pages, OpusTags/Vorbis comments, byte-exact undo
  evidence.dart    sources, reliabilities, Bayesian combination
  context.dart     folder roles, clusters, sibling consensus, patterns
  fuzzy.dart       name normalisation, Jaro-Winkler, token-set matching
  assign.dart      files ↔ tracklist (Hungarian assignment)
  discography.dart MusicBrainz artist → release groups → tracklists
  discogs.dart     the same from Discogs (token)
  chromaprint.dart Chromaprint fingerprint port; acoustid.dart lookup
  sidecars.dart    .cue, .m3u, YouTube descriptions
  batch.dart       album batch plan (fill empties, conflicts)
  musicbrainz.dart recording search → candidates
  lastfm.dart      genre suggestions
  net.dart         pacing, caching, one GET
  library.dart     folder scan, queue order, folder covers, batch targets
  store.dart       session progress, undo journal, settings
lib/ui/     the app
  tagger.dart      state: queue, player, lookups, writes, undo
  swipe_screen.dart, home_screen.dart, settings_screen.dart,
  review_sheet.dart, shelf.dart (mascot, links, manifesto), theme.dart
```

## Android storage

Writing tags into files across shared storage needs **all-files access**
(`MANAGE_EXTERNAL_STORAGE`), granted from Android's own settings screen.
It is asked for when a folder is opened, not at launch.

## Building

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

`flutter analyze` and `flutter test` never touch Gradle, so run a release
build after any change to the Android side.

### Signing

`android/app/debug.keystore` is committed on purpose (debug-only, never
used for release signing) so local and CI builds share one identity and
can install over each other. Flutter's default `android/.gitignore` has a
blanket `**/*.keystore`, so the negation below it is what lets the file be
tracked.

```sh
apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
keytool -list -v -keystore android/app/debug.keystore -storepass android -alias androiddebugkey
```

`keytool -printcert -jarfile` only understands legacy v1 JAR signing and
will wrongly call a modern APK unsigned.

### Google Play

`scripts/play-bundle.sh` builds the AAB signed with the Play upload key
(`~/.android-upload-keys/mp3sorter/`, pointed at by the gitignored
`android/key.properties`). APKs stay on the debug key.

## Releasing

Only ever through `scripts/release.sh`: it bumps the version, commits,
pushes, and verifies with `aapt2` that the APK carries the new version
before uploading. Releases are shaped to Obtainium's defaults — bare
version tag, one APK asset, version and build number bumped every time.
The application id is unchanged from the old app, so Obtainium updates it
in place.
