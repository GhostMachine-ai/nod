#!/bin/sh
set -eu
umask 077
fail() {
  printf '%s\n' "$1" >&2
  exit 1
}
[ "$#" -eq 2 ] || fail 'Usage: sh backup-all.sh /absolute/seats-root /absolute/backup-root'
seats=$1
root=$2
for path in "$seats" "$root"; do
  case "$path" in /*) ;; *) fail "Use an absolute path: $path" ;; esac
done
[ -d "$seats" ] || fail "Missing seats folder: $seats"
target="$root/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$root"
mkdir "$target"
count=0
failed=''
for script in "$seats"/*/backup.sh; do
  [ -f "$script" ] || continue
  seat=$(basename "$(dirname "$script")")
  count=$((count + 1))
  if sh "$script" "$target/$seat"; then :; else failed="$failed $seat"; fi
done
[ "$count" -gt 0 ] || fail "No seats found in $seats"
[ -z "$failed" ] || fail "Backup failed for:$failed. Completed backups are in $target"
printf 'Backed up %s seats to %s\n' "$count" "$target"
