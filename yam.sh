#!/usr/bin/env bash
# Run from a checked-out Yam repository on a local Docker host.
set +x
set -euo pipefail
unset CDPATH  # Relative paths must resolve within this checkout.

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
cd -- "$repo"

die() { printf 'Yam: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'HELP'
Yam local Docker helper

  ./yam.sh setup [--music PATH] [--port PORT] [--bind IPv4] [--dry-run]
  ./yam.sh status
  ./yam.sh bootstrap
  ./yam.sh upgrade [--dry-run]
  ./yam.sh migrate --backup FILE --source-user USER --target-user PROFILE
                   [--source-root PATH] [--source-name LABEL] [--apply]

Setup builds Yam locally and creates a private .env only on a fresh checkout.
The default address is 127.0.0.1:8080. Rerun setup without options to reuse it.
Status checks a managed installation without printing secrets.
Bootstrap prints a fresh private browser setup link before the first profile exists.
Upgrade builds the current source, backs up the existing library privately,
and restarts Yam. It never fetches new source or replaces your .env.
Migration previews a completed local Navidrome database backup by default.
These commands never publish an image, edit music, or contact a remote Docker host.
HELP
}

need_value() { [[ $# -ge 2 && -n "$2" ]] || die "Missing value for $1"; }

local_docker() {
    command -v docker >/dev/null || die 'Install Docker Engine and the Docker Compose v2 plugin first.'
    docker compose version >/dev/null || die 'Docker Compose v2 is required.'
    local endpoint
    endpoint=$(docker context inspect --format '{{.Endpoints.docker.Host}}') || die 'Cannot inspect Docker context.'
    [[ "$endpoint" == unix://* ]] || die 'Use a local Docker context (Unix socket), not a remote Docker host.'
    [[ -z "${DOCKER_HOST:-}" || "$DOCKER_HOST" == unix://* ]] || die 'DOCKER_HOST points to a remote host.'
    docker info --format '{{.ServerVersion}}' >/dev/null 2>&1 || die 'Cannot reach the local Docker engine. Start Docker and check that your account can access its Unix socket. Do not chmod the socket; use your host’s documented Docker access setup.'
}

valid_port() {
    [[ "$1" =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$1 <= 65535 ))
}

valid_ip() {
    local address=$1 octet
    local -a octets
    [[ "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS=.
    read -r -a octets <<< "$address"
    for octet in "${octets[@]}"; do
        [[ "$octet" == 0 || "$octet" != 0* ]] && (( 10#$octet <= 255 )) || return 1
    done
}

# Deliberately narrow dotenv syntax; paths with spaces, # and literal $ work.
# Reject quote/backslash/control characters instead of risking reinterpretation.
valid_dotenv_path() {
    [[ "$1" != *"'"* && "$1" != *\\* && "$1" != *$'\n'* && "$1" != *$'\r'* && "$1" != *$'\t'* ]]
}

resolve_music() {
    local selected=$1
    if [[ "$selected" == '~/'* ]]; then selected=$HOME/${selected#\~/}; fi
    valid_dotenv_path "$selected" || die 'Music path contains an unsupported quote, backslash or control character.'
    [[ -d "$selected" ]] || die "Music folder does not exist: $selected"
    music=$(cd -- "$selected" && pwd -P) || die 'Cannot access music folder.'
    valid_dotenv_path "$music" || die 'Resolved music folder cannot safely be written to .env.'
    [[ "$music" != / && "$repo" != "$music" && "$repo" != "$music/"* ]] || die 'Choose a dedicated music folder, not the checkout or a parent directory.'
}

# Build with the original project name and the exact stock compose file. External
# COMPOSE_* / Yam interpolation variables must not override the generated setup.
stock_compose() (
    unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_ENV_FILES COMPOSE_DISABLE_ENV_FILE MUSIC_PATH MUSIC_PORT BIND_ADDRESS SETUP_KEY SECURE_COOKIE SCAN_INTERVAL
    docker compose --project-directory "$repo" --project-name "$project" --env-file "$repo/.env" -f "$repo/docker-compose.yml" "$@"
)

# Build before stopping the old service. Back up the entire persistent data
# volume while the server is stopped (includes SQLite and its WAL, cover art,
# profile configuration). No live writes occur during backup. If backup fails,
# keep the original container and try to resume its previous running state.
upgrade_existing() (
    local services id state mount backup_dir temp='' archive resume_old=0 active
    command -v tar >/dev/null || die 'Install the standard tar utility before upgrading.'
    services=$(stock_compose ps --all -q music) || die 'Cannot inspect the existing Yam service.'
    [[ -n "$services" && "$services" != *$'\n'* ]] || die 'Upgrade needs exactly one existing Yam service. Start the existing project first; never delete its data volume.'
    id=$services
    state=$(docker inspect --format '{{.State.Status}}' "$id") || die 'Cannot inspect Yam service state.'
    [[ "$state" == running || "$state" == exited ]] || die 'Wait until Yam is running or fully stopped before upgrading.'
    mount=$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' "$id") || die 'Cannot verify the data volume.'
    [[ "$mount" == "${project}_library" ]] || die 'Existing Yam uses a different data volume. Keep its configuration and follow the manual backup/upgrade instructions.'
    umask 077
    backup_dir="$repo/backups"
    [[ "$backup_dir" != "$music" && "$backup_dir" != "$music/"* ]] || die 'Choose a private backup directory separate from the music folder; upgrade was not started.'
    if [[ ! -e "$backup_dir" && ! -L "$backup_dir" ]]; then
        mkdir -m 700 -- "$backup_dir" || die 'Cannot create private backup directory.'
    fi
    [[ -d "$backup_dir" && ! -L "$backup_dir" && -O "$backup_dir" && $(stat -c '%a' "$backup_dir") == 700 ]] || die 'Backups directory must be owned by you and mode 700 on a Linux filesystem.'
    temp=$(mktemp "$backup_dir/.yam-library.XXXXXXXX") || die 'Cannot create private backup file.'
    # The original container is still usable until `up` replaces it. Cleanup
    # also covers an interrupted backup or a disk-full failure.
    trap '[[ -z "${temp:-}" ]] || rm -f -- "$temp"; if (( resume_old )); then stock_compose start music || printf "Yam: Could not restart the old service; run docker compose start music.\n" >&2; fi' EXIT
    [[ $(stat -c '%a' "$temp") == 600 ]] || die 'This filesystem cannot protect your private backup.'
    printf 'Building the new image before stopping the running service…\n'
    stock_compose build music || die 'Build failed; the existing container and data are unchanged.'
    [[ $(stock_compose ps --all -q music) == "$id" ]] || die 'Yam service changed during the build; do not run simultaneous upgrades.'
    state=$(docker inspect --format '{{.State.Status}}' "$id") || die 'Cannot recheck Yam service state.'
    [[ "$state" == running || "$state" == exited ]] || die 'Wait until Yam is running or fully stopped before upgrading.'
    if [[ "$state" == running ]]; then
        resume_old=1
        stock_compose stop music || die 'Could not stop the old service for a consistent backup.'
        [[ $(docker inspect --format '{{.State.Status}}' "$id") == exited ]] || die 'Cannot confirm that the old service stopped.'
    fi
    active=$(docker ps -q --filter "volume=$mount") || die 'Cannot check for other running users of the library volume.'
    [[ -z "$active" ]] || die 'Another running container uses this library volume. Refusing to back up an active database.'
    printf 'Saving a private backup of the stopped library…\n'
    stock_compose run --rm --no-deps -T music tar -czf - -C /data . > "$temp" || die 'Backup failed; refusing to replace the old container.'
    # A successful command alone is not enough: ensure the archive is readable
    # and contains the existing database before permitting schema migrations.
    tar -tzf "$temp" ./library.db >/dev/null || die 'Backup is unreadable or missing the library database; refusing to upgrade.'
    archive="$backup_dir/yam-library-$(date -u +%Y%m%dT%H%M%SZ)-${temp##*.}.tar.gz"
    ln -T -- "$temp" "$archive" || die 'Could not preserve the backup; refusing to upgrade.'
    rm -f -- "$temp"; temp=''
    printf 'Saved backup: %s\n' "$archive"
    # If new code starts and migrates SQLite before failing its health check,
    # never automatically run old code over the possibly newer database.
    resume_old=0
    stock_compose up --no-build -d --wait --wait-timeout 120 || die 'Upgrade did not pass startup checks. Your backup and .env remain intact. Inspect docker compose logs music; do not delete the data volume.'
)

# Best effort only. A host without Python still gets Docker's own bind check.
# Bind briefly without listening, probing another service or reserving the port.
check_new_address() {
    command -v python3 >/dev/null || return 0
    local result=0
    python3 -I -S - "$bind" "$port" <<'PYTHON' || result=$?
import errno, socket, sys
with socket.socket() as sock:
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.bind((sys.argv[1], int(sys.argv[2])))
    except OSError as exc:
        if exc.errno == errno.EADDRINUSE:
            sys.exit(10)
        if exc.errno == errno.EADDRNOTAVAIL:
            sys.exit(11)
PYTHON
    case "$result" in
        10) die "Port $port is in use on $bind. No .env created. Rerun setup with a free --port (for example 8040)." ;;
        11) die "This host does not have address $bind. No .env created. Use the server's own IPv4 address or omit --bind." ;;
    esac
}

show_access() {
    local address=$bind
    [[ "$address" != 0.0.0.0 ]] || address=127.0.0.1
    printf '\nOpen http://%s:%s/ on this host.\n' "$address" "$port"
    if [[ "$bind" == 127.0.0.1 ]]; then
        printf 'From another computer, replace user@server and keep this tunnel open:\n  ssh -N -L 127.0.0.1:%s:127.0.0.1:%s user@server\nThen open the same address on that computer.\n' "$port" "$port"
    fi
    if [[ "$1" == setup ]]; then
        if [[ -n "$key" ]]; then
            printf '%s\n' 'Create the first administrator using your existing private setup key:' "  sed -n 's/^SETUP_KEY=//p' .env" 'Keep the key and .env out of screenshots and reports.'
        else
            printf '%s\n' 'Create the first administrator using a private browser setup link:' '  bash yam.sh bootstrap' 'Open the link to choose your username and password. Do not share it.'
        fi
    fi
}

print_bootstrap_link() {
    [[ -z "$key" ]] || die 'This installation already has a configured setup key. Run ./yam.sh status for its private setup instructions.'
    local target=$bind
    [[ "$target" != 0.0.0.0 ]] || target=127.0.0.1
    printf 'Use this temporary link on the Docker host. From another computer, first open an SSH tunnel:\n  ssh -N -L 127.0.0.1:%s:%s:%s user@server\n' "$port" "$target" "$port"
    if [[ "$target" != 127.0.0.1 ]]; then
        printf 'The player is bound to %s. Use the SSH tunnel for the localhost setup URL.\n' "$target"
    fi
    stock_compose exec -T music python -m apps.server.bootstrap --url "http://127.0.0.1:$port"
}

check_project_owner() {
    # Check that any old container with this project name actually belongs to
    # this checkout; never take over another running stack on the host.
    local id containers
    containers=$(docker ps -aq --filter "label=com.docker.compose.project=$project") || die 'Cannot inspect Docker project.'
    for id in $containers; do
        [[ $(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$id") == "$repo" ]] || die 'Another checkout is using this Compose project name; no container changed.'
    done
}

show_status() {
    check_project_owner
    local stage
    # Ask our own container, never a service that happens to own the host port.
    stage=$(stock_compose exec -T music python -c '
import json, urllib.request
with urllib.request.urlopen("http://127.0.0.1:8080/api/status", timeout=3) as response:
    print("setup" if json.load(response)["setup"] else "login")
') || die 'Yam is not responding. Check docker compose ps and docker compose logs --tail 30 music locally.'
    [[ "$stage" == setup || "$stage" == login ]] || die 'Unexpected response from the Yam service.'
    printf 'Yam is responding.\n'
    show_access "$stage"
}

setup() {
    local action=$1; shift
    local upgrading=0
    if [[ "$action" == upgrade ]]; then upgrading=1; fi
    if [[ "$action" == status || "$action" == bootstrap ]] && (( $# )); then die "Use ./yam.sh $action without options."; fi
    local requested_music='' requested_port='' requested_bind='' dry=0
    local music='' port=8080 bind=127.0.0.1 project='' key='' temp='' extra=''
    local fresh=1
    while (( $# )); do
        case "$1" in
            --music) need_value "$@"; requested_music=$2; shift 2 ;;
            --port) need_value "$@"; requested_port=$2; shift 2 ;;
            --bind) need_value "$@"; requested_bind=$2; shift 2 ;;
            --dry-run) dry=1; shift ;;
            -h|--help) usage; return ;;
            *) die "Unknown setup option: $1" ;;
        esac
    done
    [[ -f docker-compose.yml && -f Dockerfile ]] || die 'Run from a complete Yam checkout.'

    # Refuse custom compose projects. Starting with the stock file could bypass
    # an override and unexpectedly alter an existing deployment.
    for extra in compose.yml compose.yaml compose.override.yml compose.override.yaml docker-compose.override.yml docker-compose.override.yaml; do
        [[ ! -e "$extra" && ! -L "$extra" ]] || die 'Custom Compose files detected. Keep using your existing Docker Compose commands.'
    done

    if [[ -e .env || -L .env ]]; then
        fresh=0
        [[ ! -L .env && -f .env && -O .env ]] || die 'Existing .env must be a regular file owned by you. It was not changed.'
        [[ $(stat -c '%a' .env) == 600 ]] || die 'Existing .env must have mode 600 (chmod 600 .env on a Linux filesystem). It was not changed.'
        # Never source .env: it is data, not executable shell code. An existing
        # handwritten/edited config remains untouched and uses ordinary Compose.
        local -a config
        mapfile -t config < .env
        # Accept the previous v1 file unchanged. New v2 files have no
        # permanent setup key; existing v1 deployments retain their key.
        if [[ ${#config[@]} == 6 && "${config[0]}" == '# Yam bootstrap v1' && "${config[4]}" == SETUP_KEY=* && "${config[5]}" == COMPOSE_PROJECT_NAME=* ]]; then
            key=${config[4]#SETUP_KEY=}; project=${config[5]#COMPOSE_PROJECT_NAME=}
            [[ "$key" =~ ^[a-f0-9]{64}$ ]] || die 'Existing .env has unexpected values. It was not changed.'
        elif [[ ${#config[@]} == 5 && "${config[0]}" == '# Yam bootstrap v2' && "${config[4]}" == COMPOSE_PROJECT_NAME=* ]]; then
            project=${config[4]#COMPOSE_PROJECT_NAME=}
        else
            die 'Existing custom .env detected. It was not changed. Continue with your existing Docker Compose commands.'
        fi
        [[ "${config[1]}" == MUSIC_PATH=\'*\' && "${config[2]}" == MUSIC_PORT=* && "${config[3]}" == BIND_ADDRESS=* ]] || die 'Existing .env is not an unchanged bootstrap config. It was not changed.'
        music=${config[1]#MUSIC_PATH=\'}; music=${music%\'}
        port=${config[2]#MUSIC_PORT=}; bind=${config[3]#BIND_ADDRESS=}
        [[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die 'Existing .env has unexpected values. It was not changed.'
        [[ -z "$requested_music" && -z "$requested_port" && -z "$requested_bind" ]] || die 'Setup already exists; rerun without configuration options. Existing .env was not changed.'
        if [[ "$action" == status && ! -d "$music" ]]; then
            # A missing NAS mount must not hide service diagnostics or reveal its path.
            [[ "$music" == /* ]] && valid_dotenv_path "$music" || die 'Invalid managed music path.'
            printf 'Warning: host music folder unavailable. Check your mount before restarting or scanning.\n' >&2
        else
            resolve_music "$music"
            [[ "${config[1]}" == "MUSIC_PATH='$music'" ]] || die 'The music folder now resolves to a different directory. Review the mount before starting Yam.'
        fi
    else
        [[ "$action" != status && "$action" != bootstrap ]] || die 'No managed .env here. Run status in the original installation directory or use ./yam.sh setup for a new installation.'
        (( ! upgrading )) || die 'Upgrade requires an existing Yam bootstrap .env; create the initial installation with ./yam.sh setup.'
        project=$(basename -- "$repo" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9_-')
        [[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die 'Choose a checkout directory with a valid Compose project name (e.g. yam).'
        if [[ -n "$requested_music" ]]; then
            music=$requested_music
        elif [[ -t 0 ]]; then
            printf 'Path to your existing music folder: '
            IFS= read -r music || die 'No music folder selected.'
        else
            die 'Provide --music /path/to/your/music.'
        fi
        resolve_music "$music"
        port=${requested_port:-8080}; bind=${requested_bind:-127.0.0.1}
    fi
    valid_port "$port" || die 'Port must be 1–65535 (without leading zeros).'
    valid_ip "$bind" || die 'Bind must be an IPv4 address (127.0.0.1 by default).'
    if [[ "$action" == status ]]; then
        local_docker
        show_status
        return
    fi
    if [[ "$action" == bootstrap ]]; then
        local_docker
        check_project_owner
        print_bootstrap_link
        return
    fi
    printf 'Yam project: %s\nMusic (read only): %s\nAddress: %s:%s\n' "$project" "$music" "$bind" "$port"
    if [[ "$bind" != 127.0.0.1 ]]; then
        printf 'Warning: Yam will listen on a non-default address. Use HTTPS for remote access; do not expose this port to the internet directly.\n' >&2
    fi
    if (( dry )); then
        if (( upgrading )); then
            printf 'Dry run: would build current source, stop the existing service, make a private data backup, and restart Yam; no changes made.\n'
        elif (( fresh )); then
            printf 'Dry run: would create a private .env without a setup key, build the image and start Yam; no files or containers changed.\n'
        else
            printf 'Dry run: would reuse the existing .env and start Yam; no files or containers changed.\n'
        fi
        return
    fi
    local_docker
    local compose_help
    compose_help=$(docker compose up --help) || die 'Cannot inspect Docker Compose capabilities.'
    [[ "$compose_help" == *--wait-timeout* ]] || die 'The Docker Compose plugin is too old for startup health checks. Update the Compose v2 plugin, then retry.'
    if (( fresh )); then
        check_new_address
        # A previous Compose deployment could have no .env, or be down but
        # retain its data volume. Refuse to repurpose it or another same-name stack.
        local containers volumes named_volumes
        containers=$(docker ps -aq --filter "label=com.docker.compose.project=$project") || die 'Cannot check for an existing Docker project. Check Docker access.'
        volumes=$(docker volume ls -q --filter "label=com.docker.compose.project=$project") || die 'Cannot check for a previous Yam data volume.'
        named_volumes=$(docker volume ls -q --filter "name=${project}_library") || die 'Cannot check for an existing named library volume.'
        if grep -Fxq -- "${project}_library" <<< "$named_volumes"; then
            die 'A library volume with this project name already exists. Keep its configuration or choose a new checkout directory.'
        fi
        [[ -z "$containers" && -z "$volumes" ]] || die 'An existing Compose project or data volume has this name. Keep its configuration or choose a new checkout directory.'
        # Write the managed configuration with restrictive permissions.
        umask 077
        temp=$(mktemp "$repo/.env.yam-XXXXXXXX") || die 'Cannot create private .env in this checkout.'
        trap '[[ -z "${temp:-}" ]] || rm -f -- "$temp"' EXIT
        [[ $(stat -c '%a' "$temp") == 600 ]] || die 'This filesystem cannot protect private configuration. Move the checkout to an ext4/Linux volume (not NTFS/mergerfs).'
        printf '# Yam bootstrap v2\nMUSIC_PATH=\x27%s\x27\nMUSIC_PORT=%s\nBIND_ADDRESS=%s\nCOMPOSE_PROJECT_NAME=%s\n' "$music" "$port" "$bind" "$project" > "$temp"
        # Atomic, exclusive installation: never replace existing .env, including symlinks.
        ln -T -- "$temp" "$repo/.env" || die 'Could not install .env without overwriting an existing file. Use a Linux filesystem.'
        rm -f -- "$temp"; temp=''; trap - EXIT
        printf 'Created private .env (mode 600).\n'
    else
        printf 'Reusing existing .env without changes.\n'
    fi
    check_project_owner
    if (( upgrading )); then
        upgrade_existing
    else
        stock_compose up --build -d --wait --wait-timeout 120 || die 'Build/start failed. Your .env and data were retained; check the Docker error (including port conflicts and disk capacity) or use docker compose logs music, then rerun ./yam.sh setup.'
    fi
    if ! stock_compose exec -T music sh -c 'test -r /music && test -x /music'; then
        printf 'Warning: the container cannot read the music mount. Give UID 10001 read/traverse permission; do not make secrets world-readable.\n' >&2
    fi
    if (( fresh )); then
        show_access setup
        # Interactive installs get the normal browser wizard immediately.
        # Noninteractive/CI logs never receive a live setup capability.
        if [[ -t 1 && -z "$key" ]]; then print_bootstrap_link; fi
        printf 'Once signed in, let the library scan finish. Your music files stay unchanged.\n'
    else
        show_access login
        printf 'Run ./yam.sh status to check whether first-time setup is still needed.\n'
    fi
}

migrate() {
    local backup='' source_user='' target_user='' apply=0 source_root='' source_name=''
    while (( $# )); do
        case "$1" in
            --backup) need_value "$@"; backup=$2; shift 2 ;;
            --source-user) need_value "$@"; source_user=$2; shift 2 ;;
            --target-user) need_value "$@"; target_user=$2; shift 2 ;;
            --source-root) need_value "$@"; source_root=$2; shift 2 ;;
            --source-name) need_value "$@"; source_name=$2; shift 2 ;;
            --apply) apply=1; shift ;;
            -h|--help) usage; return ;;
            *) die "Unknown migration option: $1" ;;
        esac
    done
    if [[ -t 0 ]]; then
        if [[ -z "$backup" ]]; then printf 'Path to your completed Navidrome backup: '; IFS= read -r backup; fi
        if [[ -z "$source_user" ]]; then printf 'Navidrome username: '; IFS= read -r source_user; fi
        if [[ -z "$target_user" ]]; then printf 'Existing Yam profile: '; IFS= read -r target_user; fi
    fi
    [[ -f "$backup" && -r "$backup" && -n "$source_user" && -n "$target_user" ]] || die 'Provide a readable completed --backup, --source-user and --target-user.'
    backup=$(realpath -- "$backup") || die 'Cannot resolve backup path.'
    [[ ! -e "$backup-wal" && ! -e "$backup-journal" ]] || die 'Use a completed Navidrome backup, not its live database.'
    local_docker
    local -a args=(--source-user "$source_user" --target-user "$target_user")
    if [[ -n "$source_root" ]]; then args+=(--source-root "$source_root"); fi
    if [[ -n "$source_name" ]]; then args+=(--source-name "$source_name"); fi
    local containers id state
    containers=$(docker compose ps --all -q music) || die 'Cannot check Yam service status.'
    [[ -n "$containers" ]] || die 'Start Yam and create the destination profile first. Then stop (do not remove) the service before applying migration.'
    if (( apply )); then
        for id in $containers; do
            state=$(docker inspect --format '{{.State.Status}}' "$id") || die 'Cannot verify Yam is stopped.'
            [[ "$state" == exited ]] || die 'Stop Yam and back up its library volume after reviewing preview: docker compose stop music. Then rerun with --apply.'
        done
        args+=(--apply)
    fi
    # Tunnel only into the local Unix-socket Docker daemon; not via a URL,
    # not a web upload, no password and no shared-permission changes. A private
    # temp file in the existing /tmp tmpfs is removed with the container.
    docker compose run --rm --no-deps -T music sh -c '
        set -eu
        umask 077
        temp=$(mktemp /tmp/navidrome-backup.XXXXXXXX)
        trap '\''rm -f -- "$temp"'\'' EXIT
        cat > "$temp"
        python -m apps.server.navidrome_import --backup "$temp" "$@"
    ' sh "${args[@]}" < "$backup"
    if (( apply )); then
        printf 'Migration applied. Start Yam with: docker compose up -d\n'
    else
        printf 'Preview only. Back up Yam, stop its service and repeat with --apply if the matches look right.\n'
    fi
}

case "${1:-}" in
    setup|upgrade|status|bootstrap) setup "$@" ;;
    migrate) shift; migrate "$@" ;;
    -h|--help|'') usage ;;
    *) usage >&2; die "Unknown command: $1" ;;
esac
