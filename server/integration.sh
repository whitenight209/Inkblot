#!/bin/sh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$work"' EXIT
go build -o "$work/server" .
export INKBLOT_TEST_TOKEN="$(openssl rand -hex 32)"
INKBLOT_TOKEN="$INKBLOT_TEST_TOKEN" INKBLOT_LISTEN=127.0.0.1:18787 INKBLOT_DATA="$work/data" "$work/server" &
pid=$!
cd ../clients/macos
swift test --filter "CoreTests|SyncTests|PublicationTests"
