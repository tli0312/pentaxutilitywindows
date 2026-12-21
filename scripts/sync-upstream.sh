#!/bin/bash
# sync-upstream.sh: copy the Mac app's sources at a release tag into upstream/.
#
# Usage: scripts/sync-upstream.sh v1.0.2 [path-to-a-PentaxUtility-checkout]
#
# upstream/ is never edited by hand. It holds the Mac repo at one tag (without
# its screenshots), and UPSTREAM.lock says which. The Windows build compiles
# PTPKit, ImageKit, the Mac tests and LibRaw straight from upstream/, and
# copies the ToolKit files that build on Windows into Sources/ToolKit/Upstream.
# Everything else in upstream/ is there to compare against when porting.
#
# After a sync the script lists the Mac files that changed since the last
# one, so their Windows counterparts (docs/PORTING.md) can be brought up to date.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:?usage: scripts/sync-upstream.sh <tag> [checkout]}"
SRC="${2:-}"
REPO_URL="https://github.com/tli0312/PentaxUtility"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
if [[ -z "$SRC" ]]; then
    git clone --quiet --depth 1 --branch "$TAG" "$REPO_URL" "$work/mac"
    SRC="$work/mac"
fi
commit="$(git -C "$SRC" rev-parse HEAD)"

previous=""
[[ -f upstream/UPSTREAM.lock ]] && previous="$(sed -n 's/^commit: //p' upstream/UPSTREAM.lock)"
old="$work/old"
[[ -d upstream ]] && cp -R upstream "$old"

rm -rf upstream
mkdir -p upstream
# Everything but git data and screenshots.
tar -C "$SRC" --exclude=.git --exclude=docs/screenshots -cf - . | tar -C upstream -xf -
# So no tool takes upstream/ for a Swift package of its own.
mv upstream/Package.swift upstream/Package.swift.mac
cat > upstream/UPSTREAM.lock <<LOCK
# The Mac PentaxUtility sources in this folder. Written by scripts/sync-upstream.sh; don't edit.
repository: $REPO_URL
tag: $TAG
commit: $commit
LOCK

# ToolKit files that build on Windows as they are. PhotoPixels (Core Image)
# and CameraLink (ImageCaptureCore) have Windows versions in Sources/ToolKit.
shared_toolkit=(BodySalt.swift HotPixelCheck.swift ShotFiles.swift TestRuns.swift)
rm -rf Sources/ToolKit/Upstream
mkdir -p Sources/ToolKit/Upstream
for f in "${shared_toolkit[@]}"; do
    cp "upstream/Sources/ToolKit/$f" "Sources/ToolKit/Upstream/$f"
done
cat > Sources/ToolKit/Upstream/README.md <<'NOTE'
Copied from upstream/Sources/ToolKit by scripts/sync-upstream.sh. Don't edit these files here; change them in the Mac repo and sync.
NOTE

echo "Synced upstream/ to $TAG ($commit)."
if [[ -d "$old" && -n "$previous" && "$previous" != "$commit" ]]; then
    echo "Mac files that changed since $previous:"
    diff -rq "$old" upstream | sed -e "s#$old#upstream(old)#" || true
fi
