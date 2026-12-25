#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

INSTALL_APP=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL_APP=1 ;;
        -h|--help)
            echo "Usage: bash scripts/build_app.sh [--install]"
            echo "  Builds Cadence 2.0 (MyGo) macOS app + CLI/server binaries into dist/."
            echo "  --install  Also replace /Applications/Cadence.app with the new build."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

ARCH="$(uname -m)"
case "$ARCH" in
    arm64|aarch64) GO_ARCH="arm64" ;;
    x86_64|amd64)  GO_ARCH="amd64" ;;
    *)
        echo "Unsupported macOS architecture: $ARCH" >&2
        exit 1
        ;;
esac

PLATFORM="darwin/${GO_ARCH}"
BUILD_APP="mygo/build/darwin-${GO_ARCH}/Cadence.app"

pushd mygo >/dev/null
bun run build:web
bunx mygo build -platform "$PLATFORM" -skip-dmg
CGO_ENABLED=0 go build -o "../dist/cadence-cli" ./cmd/cadence-cli
CGO_ENABLED=0 go build -o "../dist/cadence-server" ./cmd/cadence-server
popd >/dev/null

if [[ ! -d "$BUILD_APP" ]]; then
    echo "Expected built app not found: $BUILD_APP" >&2
    exit 1
fi

mkdir -p dist
rm -rf dist/Cadence.app
ditto "$BUILD_APP" dist/Cadence.app
install -m 755 scripts/cadence dist/cadence

if [[ "$INSTALL_APP" == "1" ]]; then
    TARGET="/Applications/Cadence.app"
    STAGING="/Applications/.Cadence.app.staging.$$"
    rm -rf "$STAGING"
    ditto dist/Cadence.app "$STAGING"
    rm -rf "$TARGET"
    mv "$STAGING" "$TARGET"
    echo "Installed $TARGET"
fi

echo "dist/Cadence.app"
