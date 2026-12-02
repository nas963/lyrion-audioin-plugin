#!/usr/bin/env bash
# Copies src/AudioIn into the live Lyrion Plugins folder (without sudo).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST=/var/lib/squeezeboxserver/Plugins/AudioIn

ssh -o BatchMode=yes lyrion "rm -rf '$DEST'/* && mkdir -p '$DEST'"
scp -q -r "$ROOT"/src/AudioIn/. "lyrion:$DEST/"
echo "deploy ok: $DEST"
