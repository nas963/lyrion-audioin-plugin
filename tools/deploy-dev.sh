#!/usr/bin/env bash
# Copies src/AudioIn into the live Lyrion plugin folder on the server (without sudo) and restarts Lyrion.
# One-time setup on the server (as a user with sudo): the folder must belong to the ssh user:
#   sudo chown -R audio /var/lib/squeezeboxserver/cache/InstalledPlugins/Plugins/AudioIn
# The deployed install.xml gets VERSION (default: the next release), so Lyrion does not "update" the dev copy
# back to the older version from the repository. A release installed through Lyrion replaces the folder again.
# Usage: tools/deploy-dev.sh [version] [--no-restart]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST=/var/lib/squeezeboxserver/cache/InstalledPlugins/Plugins/AudioIn
VERSION="${1:-0.1.2}"

ssh -o BatchMode=yes lyrion "test -w '$DEST' || { echo 'not writable: $DEST (see the setup line in tools/deploy-dev.sh)' >&2; exit 1; }"
ssh -o BatchMode=yes lyrion "find '$DEST' -mindepth 1 -delete"
scp -q -r "$ROOT"/src/AudioIn/. "lyrion:$DEST/"
ssh -o BatchMode=yes lyrion "cd '$DEST' && find . -type d -exec chmod 755 {} + && find . -type f -exec chmod 644 {} + \
    && chmod 755 Bin/audioin-tap && sed -i 's#<version>[^<]*</version>#<version>$VERSION</version>#' install.xml \
    && sed -i \"s#^our \\\$VERSION = '[^']*';#our \\\$VERSION = '$VERSION';#\" Plugin.pm"
echo "deploy ok: $DEST ($VERSION)"

if [ "${2:-}" != "--no-restart" ]; then
    bash "$ROOT/../CD-plugin/tools/lms-restart.sh"
fi
