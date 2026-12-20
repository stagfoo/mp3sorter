# MP3 Sorter — tester stories

For internal/closed testers. Work through these in order; note anything confusing, slow, or broken, and whether the app ever changed something you didn't ask it to.

1. **Open your music folder.** Grant "All files access" when asked. Each track should get a card and start playing. No account, no sign-up.
2. **A folder with missing tags.** Open an album folder inside an artist folder (for example `Artist/2018 - Album`) whose tracks have no artist or album tag. The card should show them filled in, each marked `guess NN%`. Swipe right, then check the tags in another music app.
3. **Ask why.** Tap the pencil, then the number at the end of the Album field. You should see every value on offer with where it came from; pick another and it should replace the guess.
4. **Swipe up on an album.** The badge should say how many other tracks of *this album* it will change (never the whole collection). On a big album a review should list each track's changes first. A track that already names a different album should keep it unless you switch on Replace.
5. **Undo.** Tap undo after a save and after a swipe-up: the files should be exactly as before (the whole album at once for a swipe-up).
6. **Opus files.** Tag an `.opus` track and check its other tags (comments, cover) are still there afterwards.
7. **Go online.** Tap the cloud button. On an album folder you should see "Asking MusicBrainz…" and then the album it matched, with how many tracks matched and how sure it is. Turn on airplane mode and reopen the folder: it should still work from the cache.
8. **Problems.** Open an empty folder, or a missing SD card folder. You should see the critter and what to do, not a blank screen.
