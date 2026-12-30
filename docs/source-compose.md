# Install beta 3 from one Compose file

For a **fresh** installation on Linux or a NAS with Docker Engine, Compose v2
and BuildKit, download only [`compose.source.yml`](../compose.source.yml) from
this repository. Docker downloads the exact reviewed Yam beta 3 source commit
and builds it locally. The pin is application snapshot
`0de6d28bbfa747bea27553f80ca9bca5da5bc443`; the beta 3 tag additionally
contains release packaging and documentation without changing application
code. The Compose file and its image revision label use the same immutable
commit, not a mutable branch or tag. No Git checkout, separate Git installation, registry
account, or Yam image is needed. It still needs internet for the first build;
subsequent listening on your own network works without internet.

This is an alternative to [the managed setup helper](install.md), not a way to
update an existing installation. The manual Compose route does not use
`yam.sh status` or `yam.sh upgrade`. Do not point it at existing data without
first backing up and reviewing your deployment. Do not mix the two methods.

## Install on a new Docker host

Create a **new empty directory** on a Linux filesystem supporting private file
permissions (e.g. ext4), and save the Compose file there as `compose.yaml`.
Choose a project name that is not already in use; the examples use `yam-beta3`.
Before proceeding, check `docker compose ls -a` and
`docker volume ls --filter name=yam-beta3_library`; stop if a matching project
or retained volume exists. Never delete existing data to make room.

Create a private `.env`; do not overwrite any existing `.env`:

```sh
(
  set -eu
  umask 077
  key=$(openssl rand -hex 32)
  test "${#key}" = 64
  tmp=$(mktemp .env.yam-XXXXXXXX)
  trap 'rm -f -- "$tmp"' EXIT
  test "$(stat -c '%a' "$tmp")" = 600
  printf 'MUSIC_PATH=/absolute/path/to/music\nSETUP_KEY=%s\n' "$key" > "$tmp"
  ln -T -- "$tmp" .env
)
```

Stop if this command fails. It requires a filesystem with hard links and
private file permissions. An existing configuration remains untouched.

Edit `MUSIC_PATH` to the actual absolute directory on the Docker host. If the
path has spaces or dollar signs, surround it with single quotes in `.env`.
The folder must already exist and UID 10001 must be able to read/traverse it.
Do not add your password or setup key to the Compose file. If OpenSSL is not
available, generate a unique random setup key with a password manager and
enter it privately in `.env`. Never use the example path or a shared secret.

From that directory:

```sh
docker compose -p yam-beta3 up --build -d --wait --wait-timeout 120
```

Open `http://127.0.0.1:8080/` **on the Docker host** (or use an SSH tunnel
from another computer, as described in [the install guide](install.md#connect-from-another-computer)).
Print the setup key privately with `sed -n 's/^SETUP_KEY=//p' .env`, paste it
into the setup form and create your administrator. The setup key is separate
from the administrator password. Wait for imported songs to appear.

## OpenMediaVault / another Compose UI

Create a fresh Compose project (e.g. `yam-beta3`) in the UI and paste the
contents of `compose.source.yml`. Use the separate environment configuration
to set `MUSIC_PATH` and a unique random `SETUP_KEY`. Ensure that environment
file is private and stored on ext4 or another Linux filesystem. Your music
can stay on a mixed read-only pool. Choose **Build/Up**, rather than Pull.
If the UI cannot build a remote Git context or cannot use the required
Compose interpolation, use the [source archive installer](install.md#install-without-git).
No actual OpenMediaVault host was modified by this change; UI versions differ.

## Networking, troubleshooting and maintenance

The default host bind is loopback-only. For your own trusted LAN, add the
Docker host's real LAN address in `.env`, e.g. `BIND_ADDRESS=192.168.1.20`;
for a different local port add `MUSIC_PORT=8040`. Plain HTTP leaves credentials
and audio unencrypted. Use a trusted HTTPS reverse proxy for remote access,
and do not forward the raw port to the internet. Keep keys, addresses and
personal media out of shared logs and issue reports.

- `docker compose -p yam-beta3 ps` shows the published address and health.
- `docker compose -p yam-beta3 logs --tail 30 music` shows recent logs privately.
- A missing music path or setup key causes Compose configuration/startup to fail
  instead of silently creating an empty folder or enabling unprotected setup.
- A port conflict can be corrected in `.env` before retrying. Keep the same
  project name and directory every time.
- The source revision and build label are pinned to beta 3; upstream dependency
  repositories still resolve at build time. This is not a bit-for-bit image
  pin or guaranteed reproducible build. There is intentionally no automatic
  newest-version pull. Before upgrading, stop and back up the entire `library`
  volume and configuration, review the intended release and then change the
  source pin and revision label together to the verified release commit.
  Preserve the existing `.env`, project name, and named volume. Never use
  `docker compose down -v` on real data.

This file does not distribute a prebuilt Yam image. Binary publishing is a
separate release task governed by [the distribution checklist](container-distribution.md).
