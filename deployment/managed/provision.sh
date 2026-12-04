#!/bin/sh
set -eu
umask 077
fail() {
  printf '%s\n' "$1" >&2
  exit 1
}
[ "$#" -eq 6 ] || [ "$#" -eq 7 ] || fail 'Usage: sh provision.sh /absolute/bundle.tar.gz /absolute/seats-root <seat-id> <public-host> <port> /absolute/managed-settings [/absolute/privacy-notice.md]'
bundle=$1
seats=$2
seat=$3
host=$4
port=$5
managed=$6
notice=${7:-}
for path in "$bundle" "$seats" "$managed" ${notice:+"$notice"}; do
  case "$path" in /*) ;; *) fail "Use an absolute path: $path" ;; esac
done
case "$seat" in ''|*[!a-z0-9-]*|-*|*-) fail 'The seat ID must use lowercase letters, digits or hyphens, and start and end with a letter or digit.' ;; esac
[ "${#seat}" -le 40 ] || fail 'The seat ID must have at most 40 characters.'
case "$host" in ''|*[!a-z0-9.-]*|.*|*.|-*|*..*) fail 'The public host must be a lowercase DNS name without a scheme, port or path.' ;; *.*) ;; *) fail 'The public host must be a full DNS name, such as seat.example.com.' ;; esac
case "$port" in ''|*[!0-9]*|0*) fail 'The port must be a number from 1024 to 65535.' ;; esac
[ "${#port}" -le 5 ] && [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || fail 'The port must be a number from 1024 to 65535.'
[ -f "$bundle" ] && [ ! -L "$bundle" ] || fail "Missing bundle archive: $bundle"
[ -f "$bundle.sha256" ] && [ ! -L "$bundle.sha256" ] || fail "Missing bundle checksum: $bundle.sha256"
[ -f "$managed" ] && [ ! -L "$managed" ] || fail "Missing managed settings file: $managed"
if [ -n "$notice" ]; then
  [ -f "$notice" ] && [ ! -L "$notice" ] && [ -s "$notice" ] || fail "Missing privacy notice: $notice"
fi
if grep -Evq '^([A-Z][A-Z0-9_]*=.*)?$' "$managed"; then
  fail 'The managed settings file accepts NAME=value lines only.'
fi
reserved=$(grep -Eo '^(COMPOSE_PROJECT_NAME|PORT|NOD_BIND_ADDRESS|NOD_PUBLIC_URL|NOD_AUTH_TOKEN|NOD_VAULT_KEY|NOD_POSTGRES_PASSWORD|NOD_ENV_FILE|NOD_PRIVACY_NOTICE_FILE|DATABASE_URL)=' "$managed" | tr -d '=' | sort -u | tr '\n' ' ')
[ -z "$reserved" ] || fail "Remove these from the managed settings file; provision.sh sets them for each seat: $reserved"
repeated=$(sed -n 's/^\([A-Z][A-Z0-9_]*\)=.*/\1/p' "$managed" | sort | uniq -d | tr '\n' ' ')
[ -z "$repeated" ] || fail "The managed settings file sets these more than once: $repeated"
[ ! -e "$seats/$seat" ] && [ ! -L "$seats/$seat" ] || fail "That seat already exists: $seats/$seat"
for other in "$seats"/*/.env; do
  [ -f "$other" ] || continue
  ! grep -Fxq "PORT=$port" "$other" || fail "Port $port already belongs to $(dirname "$other")."
  ! grep -Fxq "NOD_PUBLIC_URL=https://$host" "$other" || fail "Host $host already belongs to $(dirname "$other")."
done
if command -v sha256sum >/dev/null 2>&1; then
  checksum() { sha256sum "$1" | awk '{print $1}'; }
else
  command -v shasum >/dev/null 2>&1 || fail 'Install sha256sum or shasum first.'
  checksum() { shasum -a 256 "$1" | awk '{print $1}'; }
fi
expected=$(awk 'NR == 1 {print $1}' "$bundle.sha256")
[ "${#expected}" -eq 64 ] && [ "$(checksum "$bundle")" = "$expected" ] || fail "Bundle checksum failed: $bundle"
mkdir -p "$seats"
staging=$(mktemp -d "$seats/.provision.XXXXXX")
created=false
started=false
cleanup() {
  result=$?
  trap - EXIT HUP INT TERM
  rm -rf "$staging"
  if [ "$result" -ne 0 ] && [ "$started" = true ]; then
    printf 'Provisioning stopped after the stack started. The seat and its data remain at %s\n' "$seats/$seat" >&2
  elif [ "$result" -ne 0 ] && [ "$created" = true ]; then
    rm -rf "${seats:?}/${seat:?}"
  fi
  exit "$result"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
tar -xzf "$bundle" -C "$staging"
set -- "$staging"/*
[ "$#" -eq 1 ] && [ -d "$1" ] && [ ! -L "$1" ] || fail 'The bundle must contain one installation folder.'
case "$(basename "$1")" in nod-server-linux-amd64|nod-server-linux-arm64) ;; *) fail 'The bundle must contain one installation folder.' ;; esac
[ ! -e "$1/.env" ] && [ ! -L "$1/.env" ] || fail 'The bundle must not contain a .env.'
mv "$1" "$seats/$seat"
created=true
cd "$seats/$seat"
COMPOSE_PROJECT_NAME="nod-$seat" sh setup.sh >/dev/null
{
  awk -F= 'FILENAME == ARGV[1] { if ($1 != "") managed[$1] = 1; next } !($1 in managed) && $1 != "PORT" && $1 != "NOD_PUBLIC_URL"' "$managed" .env
  printf 'PORT=%s\nNOD_PUBLIC_URL=https://%s\n' "$port" "$host"
  grep -v '^$' "$managed" || true
} > .env.next
chmod 600 .env.next
mv .env.next .env
started=true
sh install.sh >/dev/null
if [ -n "$notice" ]; then
  docker compose --file compose.yaml --env-file .env exec -T server node -e 'require("node:fs").writeFileSync("/var/lib/nod/privacy-notice.md", require("node:fs").readFileSync(0), { mode: 0o600 })' < "$notice"
  printf 'NOD_PRIVACY_NOTICE_FILE=/var/lib/nod/privacy-notice.md\n' >> .env
  docker compose --file compose.yaml --env-file .env up -d --no-build --wait --wait-timeout 180
fi
printf 'Seat %s is running on 127.0.0.1:%s.\n' "$seat" "$port"
printf 'Add this site to the shared proxy, then reload it:\n\n%s {\n\treverse_proxy 127.0.0.1:%s\n}\n\n' "$host" "$port"
printf 'Its access token is NOD_AUTH_TOKEN in %s/.env.\n' "$seats/$seat"
