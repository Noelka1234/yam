# First launch: your private setup link

This guide applies to the development checkout with private-link setup. The
beta 2 and beta 3 source archives and their pinned one-file Compose installers
use the original setup key: follow the instructions in the archive you installed.

On a new development installation, no permanent setup key is generated. Run
`bash yam.sh setup` as before. In an interactive terminal, the helper prints a
private browser link. Open it within ten minutes, choose your username and
password, and click Create profile. Afterward you can sign in normally on any
supported client. A fresh setup link is single-use; it is not your password.

If setup was run noninteractively, or the link expired, run:

```sh
bash yam.sh bootstrap
```

For manual Compose or a NAS installation, generate the link inside the running
container (no password or token on the command line):

```sh
docker compose exec music python -m apps.server.bootstrap
```

If your player uses another port, add e.g.
`--url http://127.0.0.1:8040`. Use a terminal on the Docker host. For a headless
host, keep an SSH tunnel to the actual bound server address open and open the
localhost link in your own browser. For example (replace the login):

```sh
ssh -N -L 127.0.0.1:8080:127.0.0.1:8080 user@server
```

If Yam binds to a LAN address rather than loopback, use that address as the
tunnel destination. With a trusted HTTPS reverse proxy already configured, you
may instead pass its actual URL, e.g.
`--url https://music.example.org`, to the Docker-exec command. For secure-cookie
installations use the HTTPS URL. Do not send the setup link over plain LAN HTTP,
paste it in issue reports, or share terminal output containing the link.
The browser's URL fragment is cleared when Yam loads.

Mobile clients show the pending setup instructions until you create the
administrator through the browser, then tap **Check again** to sign in.

The normal player port cannot mint setup links or create the first admin
without one, even when it is on a LAN or behind a reverse proxy. The authority
to generate a link is local access to the private Yam container/database, not
an IP address or forwarded HTTP header. A new link invalidates the previous
one, expires after ten minutes, and successful account creation consumes it.

## Existing configurations and remote bootstrap

Do not change existing .env files, volumes, or credentials during an upgrade.
If an explicit nonempty `SETUP_KEY` is already configured, Yam keeps the original
key requirement; the local-link command will not bypass it. Administrators
who deliberately require remote setup can still opt into a long random key
and finish over trusted HTTPS. Never expose a weak or shared setup key.
Once the first account exists, neither setup method creates another admin.

## One-file installation release staging

`compose.source.yml` remains pinned to the beta 3 application snapshot
`0de6d28bbfa747bea27553f80ca9bca5da5bc443` and retains its
required setup key. Removing that key before pinning new server code would
allow arbitrary clients to claim the old application; do not do so.

For review, `compose.source.next.yml` builds locally from this checkout, uses a
private `.env` with `MUSIC_PATH` (and no required setup key), and supports the
same private browser-link wizard:

```sh
docker compose -f compose.source.next.yml -p yam-review up --build -d --wait --wait-timeout 120
docker compose -f compose.source.next.yml -p yam-review exec music python -m apps.server.bootstrap
```

Use a new empty project with a dedicated test music directory, and never reuse
an existing configuration or data volume. For actual release packaging, after
verifying the new bootstrap implementation, copy the new template to
`compose.source.yml` and replace its local build context with a **literal full
commit SHA** of the verified new source and matching OCI revision label. Run
`YAM_TEST_INSTALL=1 bash scripts/check_source_compose.sh pinned-link` against that exact commit on a disposable Docker host before publishing
the new one-file installer. Do not use a floating source branch.
