# Play Console answers

Prepared from the release build (1.0.15) and the code. Merged permissions:
`MANAGE_EXTERNAL_STORAGE`, `READ_EXTERNAL_STORAGE`, `READ_MEDIA_AUDIO`,
`INTERNET`, `ACCESS_NETWORK_STATE`. No in-app products.

## In-app products

| Field | Value |
| --- | --- |
| None | MP3 Sorter is free, with no purchases |

## Data safety

**For Al to confirm before submitting**: Play counts data as *collected* when
the app sends it off the device, even to a third party the developer never
hears from. With online lookups on (off by default), track titles, artist and
album names go to MusicBrainz, artist names to Deezer (for artist photos),
and optionally a fingerprint to AcoustID. That
reads as collection of "Audio files: music files" information, optional,
for app functionality, not shared (each transfer is the user's own action to
a service they switched on), encrypted in transit.

| Question | Answer |
| --- | --- |
| Does your app collect or share any of the required user data types? | **Yes** |
| Data type | Audio → Music files (track titles, artist and album names; the optional AcoustID fingerprint) |
| Collected / shared | Collected: yes. Shared: no (user-initiated, to services the user switched on) |
| Processed ephemerally? | No (the third-party services may log requests) |
| Required or optional | **Optional**: online lookups are off by default |
| Purpose | App functionality |
| Is all of the user data collected by your app encrypted in transit? | **Yes** (HTTPS only) |
| Do you provide a way for users to request that their data is deleted? | Nothing reaches Stagfoo. Settings, keys and the lookup cache live on the device and go with uninstall or "Clear data". |

## Privacy policy URL

https://stagfoo.com/privacy/mp3sorter

## App content

| Section | Answer |
| --- | --- |
| Ads | **No**, the app contains no ads |
| App access | All functionality is available without special access (no login). Optional keys (Discogs, AcoustID, Last.fm) are the user's own. |
| Target audience | 13 and over |
| Content rating (IARC questionnaire) | Category: Utility / productivity (or Music). Violence, sexuality, language, drugs, gambling: **No** to all. User-generated content shared between users: **No**. Expect Everyone / PEGI 3. |
| News app | No |
| Government app | No |
| Financial features | None |
| Health | No |

## All files access declaration (MANAGE_EXTERNAL_STORAGE)

Play requires this for the permission. Use the "File management" core use case
(or "Media editing" if offered).

> MP3 Sorter is a music tag editor. Its core purpose is reading and writing
> the metadata tags (artist, album, title, year, cover) inside the user's own
> audio files, wherever they keep them: Music, Download, an SD card, or
> folders synced from a computer. Writing a tag means rewriting the file in
> place. MediaStore only lets an app modify audio files it created, or each
> file after its own system prompt, which makes tagging a folder of hundreds
> of tracks unusable; the Storage Access Framework cannot reach Download's
> root on Android 11+ and loses access to folders across restarts. The app
> changes only files the user saves, and only their tags; every change can be
> undone. Audio is never uploaded.

Attach a short screen recording: grant access, open a music folder, a card
fills in the missing artist from the folder name, swipe right to save, then
show the tag in another music app.
