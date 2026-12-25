#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR/mygo"

echo "==> Go vet"
go vet ./...

echo "==> Go test (race)"
go test -race -count=1 ./...

echo "==> Frontend typecheck & tests"
bun run typecheck
bun test

echo "==> Frontend production build"
bun run build:web

echo "==> Cross-platform headless build checks (CGO_ENABLED=0)"
TMP_OUT="$(mktemp -d)"
trap 'rm -rf "$TMP_OUT"' EXIT
CGO_ENABLED=0 GOOS=darwin  GOARCH=arm64 go build -o "$TMP_OUT/cadence-server-darwin"  ./cmd/cadence-server
CGO_ENABLED=0 GOOS=linux   GOARCH=amd64 go build -o "$TMP_OUT/cadence-server-linux"   ./cmd/cadence-server
CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -o "$TMP_OUT/cadence-server-win.exe" ./cmd/cadence-server
CGO_ENABLED=0 GOOS=darwin  GOARCH=arm64 go build -o "$TMP_OUT/cadence-cli-darwin"     ./cmd/cadence-cli
CGO_ENABLED=0 GOOS=linux   GOARCH=amd64 go build -o "$TMP_OUT/cadence-cli-linux"      ./cmd/cadence-cli
CGO_ENABLED=0 GOOS=windows GOARCH=amd64 go build -o "$TMP_OUT/cadence-cli-win.exe"    ./cmd/cadence-cli
echo "All CI checks passed."
