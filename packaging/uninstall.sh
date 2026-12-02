#!/usr/bin/env bash
# Removes the AudioIn plugin. Run as root:
#   sudo bash uninstall.sh
# Restarts Lyrion. Recorded albums (AudioIn-Rips) stay, and the squeezeboxserver user stays in the audio group.
set -euo pipefail

STAGE="$(cd "$(dirname "$0")" && pwd)"
PREFS=/var/lib/squeezeboxserver/prefs
PLUGIN=/var/lib/squeezeboxserver/cache/InstalledPlugins/Plugins/AudioIn
OLD_PLUGIN=/var/lib/squeezeboxserver/Plugins/AudioIn
EXT_PREFS="$PREFS/plugin/extensions.prefs"
REPO_URL=https://nas963.github.io/lyrion-audioin-plugin/repo.xml
CUSTOM="$PREFS/material-skin/custom.js"

# Removes only the AudioIn block from the file (from "// AudioIn start" to "// AudioIn end"); the rest is not touched.
# The write is atomic (a temp file in the same folder, then rename). A file without the block does not change.
remove_audioin_block() {
    perl -e '
        my $file = shift;
        open my $in, "<:raw", $file or die "$file: $!\n";
        local $/;
        my $text = <$in>;
        close $in;
        my ($s, $e) = ("// AudioIn start", "// AudioIn end");
        my $new = $text;
        $new =~ s/^\Q$s\E[ \t]*\r?\n.*?^\Q$e\E[ \t]*(?:\r?\n|\z)//ms;
        $new =~ s/^\Q$s\E[ \t]*(?:\r?\n|\z)(?:\(function \(\) \{[^\n]*\n.*?^\}\)\(\);[ \t]*(?:\r?\n|\z))?//ms;
        $new =~ s/^\Q$e\E[ \t]*(?:\r?\n|\z)//m;
        exit 0 if $new eq $text;
        my $mode = (stat $file)[2] & 07777;
        my $tmp = "$file.audioin.$$";
        open my $out, ">:raw", $tmp or die "$tmp: $!\n";
        print {$out} $new or die "$tmp: $!\n";
        close $out or die "$tmp: $!\n";
        chmod $mode, $tmp;
        rename $tmp, $file or do { unlink $tmp; die "$file: $!\n" };
    ' "$1"
}

main() {
    [ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo bash uninstall.sh"; exit 1; }

    # Lyrion is stopped while the plugin and prefs change (it writes its prefs on shutdown)
    systemctl stop lyrionmusicserver
    rm -rf "$PLUGIN" "$OLD_PLUGIN"
    if [ -f "$EXT_PREFS" ] && [ -f "$STAGE/lms-repo.py" ]; then
        python3 "$STAGE/lms-repo.py" remove "$EXT_PREFS" AudioIn "$REPO_URL"
    fi
    rm -f /etc/tmpfiles.d/audioin.conf
    rm -rf /run/audioin /dev/shm/audioin

    if [ -f "$CUSTOM" ]; then
        remove_audioin_block "$CUSTOM"
    fi

    echo "Recordings and albums (AudioIn-Rips) and the user in the audio group are left untouched."
    systemctl start lyrionmusicserver
    systemctl is-active lyrionmusicserver
    echo "REMOVED"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
