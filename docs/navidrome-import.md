# Move from Navidrome to Yam (preview)

You can try Yam against the same music folder without moving your music or changing Navidrome. Yam's offline importer reads a **completed Navidrome SQLite backup**, maps tracks to an already-scanned Yam library, and merges selected listener data into one existing Yam profile. It never needs a Navidrome password, network connection, or write access to your music. The default is a read-only dry run.

## Docker Compose

1. Start Yam, create the destination profile, and let its music scan finish. Verify your albums and tracks are available.
2. Make a Navidrome backup using its [official backup instructions](https://www.navidrome.org/docs/usage/admin/cli/backup/), or select a finished automatic backup. For a Compose service named `navidrome`, the command is `docker compose run --rm navidrome backup create` from that service's Compose project. Do not copy the live `navidrome.db` by itself: it could be incomplete. Never upload the backup or expose it via the web server; it can contain credentials and other users' private data.
3. Keep the backup in a private local directory. From the **Yam** checkout run:

```sh
./yam.sh migrate
```

The helper asks for the backup file, its Navidrome username and the existing Yam profile name. Alternatively, supply them directly:

```sh
./yam.sh migrate --backup '/absolute/private/path/navidrome_backup.db' \
  --source-user 'navidrome-user' --target-user 'Yam profile'
```

The backup is streamed into a private, temporary file on the same host's local Docker engine; it is not uploaded to a website, placed in the music library, or made world-readable. The temporary file is stored in the container's `/tmp` tmpfs and removed with the container. Make sure the host has enough temporary memory for your backup file. Remote Docker contexts are refused. The preview does not edit your source backup or Yam's library data.

The report lists planned playlist/favorite/history additions, ambiguous or missing matches, and up to 20 unmatched track examples. Review it before applying. Track matches require a unique relative or exact path, compatible duration and nonconflicting tags, or unique exact normalized title/artist/album with compatible duration and disc/track number. Unavailable Yam tracks, duplicate candidates, and unmatched tracks are skipped rather than guessed. Optionally add `--source-root /old/music` for older Navidrome backups that use an absolute file path. Music files are not accessed by the importer.

4. Stop (do not remove) the **Yam** service using `docker compose stop music` and back up its existing named `library` volume before applying the changes. Repeat the migration command with `--apply` added. This performs an atomic, additive import; the helper refuses to apply while Yam's service is not stopped. Then start Yam again with `docker compose up -d` and sign in to the destination profile. Your favorites, imported lists, and timestamped history should appear; the recommendation engine will see imported actual play dates. If desired, repeat for another explicitly chosen profile.

For an ordinary installation run `python -m apps.server.navidrome_import --backup /path/to/backup.db --yam-db /path/to/Yam/data/library.db --source-user Alice --target-user Alice` from the Yam checkout. Use `--apply` only after review. All data stays local to the administrator's machine.

## What moves

- **Song favorites** from the selected account. Existing Yam favorites remain in place. Artist/album favorites and star dates are not imported.
- **Owned static playlists**, with matched tracks in source order. Existing unrelated playlists are not overwritten: if a name is taken, an imported list receives a `(Navidrome)` suffix. Duplicate occurrences of a song are collapsed because Yam playlists hold unique track IDs. Empty and partially matched static lists can be imported. Dynamic smart rules, other users' playlists (even if public), cover art, sharing, and synchronization settings are not copied.
- **Timestamped scrobbles** where the backup has them. No invented skip/finish outcomes are added. Older databases may instead have only a count and last-play time: Yam stores the count in `navidrome_imported_counts` and adds the actual known last-play time where available. Imported aggregate counts are retained for future statistics, not fabricated as historical individual plays. Consequently, older play totals are not reproduced in Yam's recent-play UI. Navidrome ratings, passwords, accounts, API tokens, server settings, and play queues are not imported.

Repeated imports with the same backup are additive and idempotent: no duplicate history rows or playlists are created. Later backups from the same source can add newer events and missing playlist tracks, after review. Imported playlists retain their Yam names and existing order; newly matched entries append, not rearrange. The importer will not recreate an imported playlist that you deleted. It does not mirror source deletions, unlikes, or removed playlist tracks. Reimporting can re-add a favorite or track you removed locally. Backups must be from the same Navidrome account/database lineage; when importing two independent servers, set different stable `--source-name` labels and keep using those labels. It does not infer a duplicate history event already manually recorded in Yam.

Supports the Navidrome SQLite backup layout with `user`, `media_file`, `annotation`, `playlist` (`owner_id`), and `playlist_tracks` tables, plus optional `scrobbles`. Tested against synthetic fixtures matching official schema migrations (modern millisecond annotation dates and legacy ISO date strings); not yet validated against a live Navidrome instance. If a database layout cannot be recognized, nothing is committed.
