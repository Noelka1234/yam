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

Apple Music export formats need validation before direct import can be supported. For now, enter favorite artists and genres manually. Apple users can request their data separately from [Apple Data & Privacy](https://privacy.apple.com/).
