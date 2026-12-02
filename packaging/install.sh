#!/usr/bin/env bash
# Installs the AudioIn plugin (Audio input). Run as root from the unpacked package:
#   sudo bash install.sh
# The plugin goes where Lyrion puts it too (cache/InstalledPlugins) and is registered in Lyrion with its
# repository, so Lyrion then updates it itself, like any other plugin. This script is needed
# only once, for the system part (tmpfiles, audio group) that Lyrion cannot do itself.
# Lyrion is stopped while the plugin and settings change, which interrupts playback on all players.
# It does not install packages (alsa-utils, flac) itself: it only prints what is missing.
set -euo pipefail

STAGE="$(cd "$(dirname "$0")" && pwd)"
LMS=/var/lib/squeezeboxserver
INSTALLED="$LMS/cache/InstalledPlugins/Plugins"
PLUGIN="$INSTALLED/AudioIn"
OLD_PLUGIN="$LMS/Plugins/AudioIn"    # manual installation: Lyrion does not update it
EXT_PREFS="$LMS/prefs/plugin/extensions.prefs"
REPO_URL=https://nas963.github.io/lyrion-audioin-plugin/repo.xml

# tool -> Debian package
TOOLS="arecord:alsa-utils flac:flac metaflac:flac"

[ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo bash install.sh"; exit 1; }
command -v systemctl >/dev/null || { echo "The package is for Debian/Ubuntu with systemd."; exit 1; }
systemctl cat lyrionmusicserver >/dev/null 2>&1 || { echo "The lyrionmusicserver service was not found."; exit 1; }
[ -f "$STAGE/AudioIn/install.xml" ] || { echo "No plugin in $STAGE"; exit 1; }

command -v python3 >/dev/null || { echo "python3 is required."; exit 1; }
echo "Lyrion is stopped during the installation (playback stops)."

trap 'echo "ERROR: the installation did not finish. To undo: curl -fsSL https://github.com/nas963/lyrion-audioin-plugin/releases/latest/download/get.sh | sudo bash -s uninstall"; systemctl start lyrionmusicserver || true' ERR

# Plugin: owner squeezeboxserver, folders 755, files 644, audioin-tap executable (LMS looks for it with -x).
# Plugin: as if Lyrion had installed it, and the entry in extensions.prefs (plugin + repository).
# Lyrion must be stopped: it writes its prefs on shutdown.
systemctl stop lyrionmusicserver
rm -rf "$OLD_PLUGIN"
mkdir -p "$INSTALLED"
chown squeezeboxserver:nogroup "$LMS/cache/InstalledPlugins" "$INSTALLED"
rm -rf "$PLUGIN"
cp -r "$STAGE/AudioIn" "$PLUGIN"
chown -R squeezeboxserver:nogroup "$PLUGIN"
find "$PLUGIN" -type d -exec chmod 755 {} +
find "$PLUGIN" -type f -exec chmod 644 {} +
chmod 755 "$PLUGIN/Bin/audioin-tap"
install -d -o squeezeboxserver -g nogroup -m 755 "$(dirname "$EXT_PREFS")"
python3 "$STAGE/lms-repo.py" add "$EXT_PREFS" AudioIn "$REPO_URL"
chown squeezeboxserver:nogroup "$EXT_PREFS"
echo "The plugin is in $PLUGIN; Lyrion updates it (repository $REPO_URL)."

# Folder for the helper process socket (in RAM); without it the plugin uses /dev/shm/audioin.
if [ -f "$STAGE/system/tmpfiles-audioin.conf" ]; then
    install -m 644 "$STAGE/system/tmpfiles-audioin.conf" /etc/tmpfiles.d/audioin.conf
    systemd-tmpfiles --create /etc/tmpfiles.d/audioin.conf
    echo "/run/audioin was created (tmpfiles)."
fi

# Access to the sound card.
if getent group audio >/dev/null && id squeezeboxserver >/dev/null 2>&1; then
    usermod -aG audio squeezeboxserver
    echo "The squeezeboxserver user is in the audio group."
fi

# Tools: check only.
missing=""
for pair in $TOOLS; do
    tool="${pair%%:*}"
    pkg="${pair#*:}"
    if [ ! -x "/usr/bin/$tool" ] && [ ! -x "/bin/$tool" ] && ! command -v "$tool" >/dev/null; then
        case " $missing " in *" $pkg "*) ;; *) missing="$missing $pkg" ;; esac
    fi
done
if [ -n "$missing" ]; then
    echo
    echo "Some tools are missing. Install them like this, then restart Lyrion:"
    echo "  sudo apt install$missing"
    echo
fi

systemctl start lyrionmusicserver
systemctl is-active lyrionmusicserver
echo "INSTALLED"
