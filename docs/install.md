# Install Yam on a Linux host

## Before you start

Use a local [Docker Engine](https://docs.docker.com/engine/install/) with the [Compose plugin](https://docs.docker.com/compose/install/linux/) and Bash. Check the actual commands on the Docker host. The helper needs Compose with health-check waiting and a local Unix socket.

```sh
docker info --format '{{.ServerVersion}}'
docker compose version
docker compose up --help | grep -- --wait-timeout
```

If a command fails, check the daemon, local Docker context and your account’s Docker access before setup. Follow [Docker’s Debian instructions](https://docs.docker.com/engine/install/debian/) if the plugin package is unavailable in your chosen repository. Avoid changing Docker socket permissions.

Start with a small folder of music you can use. Keep the installation on a Linux filesystem that supports private permissions and hard links. The first build needs internet for the base image, FFmpeg and Python dependencies. No registry login or extra service is required. After setup, the server and web player work on your LAN without internet.

## Install from a single Compose file

For a fresh beta 3 project, [the remote-source Compose option](source-compose.md)
lets Docker build the reviewed source directly. No source checkout or host Git
installation is needed. The managed helper below remains the recommended
method if you want its guided setup and backed-up upgrade workflow.

## Install without Git

Download **Source code (tar.gz)** from [beta 3](https://github.com/Noelka1234/yam/releases/tag/v0.1.0-beta.3) or choose a reviewed source revision. Transfer the archive to the host as `yam-source.tar.gz`. From its parent directory use a new, empty installation path. Stop if that directory exists.

```sh
mkdir yam &&
tar -xzf yam-source.tar.gz --strip-components=1 -C yam &&
cd yam &&
bash yam.sh setup
```

Enter the absolute path to the music folder when asked. Keep this directory and its private `.env` for future upgrades. With Git, follow [Quick start](../README.md#quick-start).

## Connect from another computer

The default is host-only. On your computer, replace `user@server` with the SSH login for your Docker host.

```sh
ssh -N -L 127.0.0.1:8080:127.0.0.1:8080 user@server
```

Keep that session open and go to **http://127.0.0.1:8080/** in your local browser. If the server port is 8040, change the last 8080 to 8040. The first port is the one you open locally.

For direct access from a phone on your own trusted LAN, select the **server’s own LAN address during first setup**. Replace the example address and folder. The dry run previews the plan without contacting Docker. Run only one installation method.

```sh
bash yam.sh setup --music '/srv/music' --bind 192.168.1.20 --port 8040 --dry-run
bash yam.sh setup --music '/srv/music' --bind 192.168.1.20 --port 8040
```

Open **http://192.168.1.20:8040/** using your server’s actual address. Plain HTTP leaves logins and audio unencrypted. Use a trusted HTTPS reverse proxy for remote access and web app installation. Keep raw Docker ports off the public internet. See [phones and tablets](../README.md#phones-and-tablets).

## First sign-in and recovery

For development source with the new private-link setup, open the ten-minute
link printed by the interactive helper or run `bash yam.sh bootstrap`.
No permanent setup key is generated. [Private setup and manual Compose guide](private-setup.md).
The beta 2 and beta 3 source archives and their pinned one-file Compose
installers still require the original key; the next source Compose release
must be pinned to verified private-link server code.

- **Setup key (beta 2/3 or explicitly configured legacy installations)** means the random secret in the installation’s `.env`. On the Docker host in that directory, privately run `sed -n 's/^SETUP_KEY=//p' .env`. Enter just that value when creating the first administrator. Use the new account password on subsequent visits. Never paste the key into a public report.
- **Lost the address?** On beta 2 and later, `bash yam.sh status` checks the managed container and shows the address and sign-in instructions. It leaves files and containers unchanged. On the beta 1 archive use `docker compose ps` to see the published address.
- **Port already in use** on a fresh install? Choose another with `bash yam.sh setup --music '/srv/music' --port 8040`. Beta 2 and later check for a busy port before creating a configuration when host Python 3 is available. Docker still makes the final bind. If a failed start already created a managed `.env`, change only `MUSIC_PORT` while stopped, preserve permissions and run `bash yam.sh setup` without flags. Restarting an existing container alone cannot apply changed port mappings.
- **Build or startup failed?** Check available disk space and `docker compose logs --tail 30 music` privately. Rerunning setup reuses the generated configuration. Custom Compose files and handwritten configurations use the original manual procedure.
- **No songs?** Check that the host path is actually mounted and points to a folder containing music. The container runs as UID 10001 and needs directory traversal and file read access. Verify with `docker compose exec -T music sh -c 'test -r /music && test -x /music && echo readable'`. An empty mount can make existing tracks unavailable. Restore the mount before rescanning.
- **OpenMediaVault** can keep music on the read-only media pool. Put the checkout, configuration and Docker data on a Linux filesystem such as ext4 where the helper can enforce mode 600 on `.env`. It will not change file ownership.
- **Upgrading?** Follow the [backup and upgrade guide](../README.md#upgrading-an-existing-installation). Preserve your original project name and named volume. Do not initialize a second project over existing data or run `down -v`.

<details>
<summary>Manual Compose setup (advanced)</summary>

For development source with private-link setup, create a private `.env` (mode 600) in the repository root with your existing music directory. Set the bind address explicitly:

```dotenv
MUSIC_PATH='/absolute/path/to/your/music'
BIND_ADDRESS=127.0.0.1
```

**Before starting beta 2 or beta 3 source archives, also set a strong random
`SETUP_KEY` in the private `.env` file** (an unconfigured older server without
a key can be claimed by an unauthenticated visitor). Follow the safe key
generation steps in the [pinned installer guide](source-compose.md#install-on-a-new-docker-host).

```sh
docker compose up --build -d
docker compose logs -f music
```

Use the [private setup command](private-setup.md) for development source. For beta 2 and beta 3, use the key-based instructions above. Preserve your existing `.env` on upgrades.

</details>
