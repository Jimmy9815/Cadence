# Source from the package root. Swift Build scans even incomplete, retired SDKs.
# Expose only the active SDK via local links without modifying the installation.
orderboard_select_sdk() {
    local clt=/Library/Developer/CommandLineTools
    local dev="$PWD/.build/CommandLineTools"
    local sdk
    sdk=$(cd "$clt/SDKs/MacOSX.sdk" && pwd -P) || return 1
    mkdir -p "$dev/SDKs" "$dev/Developer/Library" || return 1
    ln -sfn "$clt/usr" "$dev/usr" || return 1
    ln -sfn "$clt/Library" "$dev/Library" || return 1
    ln -sfn "$sdk" "$dev/SDKs/${sdk##*/}" || return 1
    ln -sfn "${sdk##*/}" "$dev/SDKs/MacOSX.sdk" || return 1
    ln -sfn "$clt/Library/Developer/usr" "$dev/Developer/usr" || return 1
    ln -sfn "$clt/Library/Developer/Frameworks" "$dev/Developer/Library/Frameworks" || return 1
    export DEVELOPER_DIR="$dev"
}
orderboard_select_sdk
