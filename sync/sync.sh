#!/usr/bin/env bash
# Pull the rides Fiido Ride uploaded to Incognita off the Pi and rebuild data/fiido.sqlite.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
pi="pi-cloud"
raw="/home/mnalavadi/incognita/incognita_raw_data"
rides="$repo/data/rides"
last_pull="$rides/.last-pull"
first_upload_day="2026-12-08"

mkdir -p "$rides"
since="$(cat "$last_pull" 2>/dev/null || echo "$first_upload_day")"
started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
pulled="$(mktemp -d)"
trap 'rm -rf "$pulled"' EXIT

ssh "$pi" "cd '$raw/fiido_rides' && find . -name '*.json.gz' -newermt '$since'" > "$pulled/list"
echo "$(wc -l < "$pulled/list" | tr -d ' ') ride file(s) since $since"

if [ -s "$pulled/list" ]; then
    rsync -a --files-from="$pulled/list" "$pi:$raw/fiido_rides/" "$pulled/raw/"
    while read -r file; do
        gunzip -c "$pulled/raw/$file" > "$rides/$(basename "$file" .gz)"
    done < "$pulled/list"
fi

(cd "$repo/ios-app/FiidoKit" && swift build -c release --product fiido-convert --quiet)
"$repo/ios-app/FiidoKit/.build/release/fiido-convert" "$rides" "$repo/data/fiido.sqlite"
echo "$started" > "$last_pull"
