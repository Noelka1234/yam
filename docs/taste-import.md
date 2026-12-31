# Import your music taste

Your optional taste profile helps Yam choose music in DJ and Daily Mixes without contacting a streaming service. It never streams or downloads Spotify or Apple Music tracks. The music must already be in your Yam library.

## Choose favorites now

Open **Mixes → Your music taste** (or Settings). Enter artist and genre names, one per line, and save. Use names from your library. Clear and save the fields to remove manual preferences. This works from the browser and the Android/iOS clients when connected to your Yam server.

## Import Spotify listening history

1. Request your music listening history from Spotify's [account privacy page](https://www.spotify.com/account/privacy/). Spotify describes the [standard and extended JSON data exports](https://support.spotify.com/us/article/understanding-your-data/).
2. Extract the download on your own device. In Yam's browser player, select only the standard music streaming history JSON files or the extended streaming history JSON files. Choose one format, not both. Never select the entire account archive or unrelated data.
3. Preview the import. Yam shows the number of retained track preferences, uniquely matched tracks, ambiguous matches, unmatched tracks and represented local artists. Confirm **Replace imported taste** only when you're happy with the preview.
4. Open Mixes or refresh DJ picks. New preferences apply to the current signed-in Yam profile across clients. You can replace or remove imported taste anytime without removing actual Yam likes or playback history.

The browser aggregates repeated music plays into up to 1,000 bounded preferences (up to 20 files, 24 MB each, 60 MB total). It sends only artist, title, album if available, and a coarse numeric preference to your configured Yam server. IP addresses, account identities, playback dates, private playlists, device information and raw archives are not sent. The server stores only these per-user preferences; the person operating your self-hosted server can access its database, so use a server you trust. No Spotify API credentials, continuous synchronization, external lookup, or third-party cloud processing are required. Older/imported preferences are weaker than ongoing Yam feedback.

A recording is matched only by normalized exact title and artist, plus album when provided, and only when a single local track qualifies. Non-unique or unmatched recordings are not assigned to a track. A known artist can still shape recommendations even if their specific recording isn't in your library. Imported records are taste signals, not fabricated Yam plays: they do not count toward Yam Replay totals and do not automatically like music.

## Import Spotify liked songs separately

1. Request **Account data** (not just extended streaming history) at [Spotify account privacy](https://www.spotify.com/account/privacy/). Spotify's [data export documentation](https://support.spotify.com/us/article/understanding-your-data/) describes **Your Library** as a snapshot of saved songs, artists, albums and other items.
2. Extract the archive on your own device. In Yam's browser player, navigate to **Liked songs → Import Spotify liked songs**, or use the separate saved songs button in **Your music taste**.
3. Select `YourLibrary.json` only. Yam supports the saved music `tracks` list containing `artist`, `track`, `album` and Spotify track `uri`. It accepts up to 5,000 entries (24 MB file limit); incomplete metadata, local-only Spotify entries and nonmusic items are not imported.
4. Choose **Preview saved songs** to see how many unique song identities match, are ambiguous, are unmatched, are already liked, or can be added. If you're happy with the preview, choose **Add matched songs to Liked Songs**.

This optional action adds likes to your current Yam profile. It does not replace existing likes, import other users' data, create listening history, or change the shared audio library. The same file can be imported again without duplicates; a preview is required and changed library matches must be previewed again. Match requires an exact normalized track artist, title and album with only one available local recording. Saved albums/artists do not imply saved songs; `Playlist*.json`, history files, podcasts and unrelated files are not supported here. No music is fetched. Only track artist, title and album, and confirmed local match IDs, reach your Yam server; Spotify URIs and the original file remain in the browser.

Import from the web player while signed into your profile; the resulting likes appear across your other Yam clients on that server. Removing history-derived taste preferences does not remove these explicit likes. You can unlike individual songs in the normal Liked Songs view.

Apple Music export formats need validation before direct import can be supported. For now, enter favorite artists and genres manually. Apple users can request their data separately from [Apple Data & Privacy](https://privacy.apple.com/).
