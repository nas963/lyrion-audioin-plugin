# AudioIn for Lyrion

A Lyrion Music Server plugin for analog sources: a turntable (through a phono preamp), a cassette deck, a tuner,
a reel-to-reel or any line-level source connected to a sound card on the server. You can **listen** to it on any
Lyrion player, with pause and timeshift, and **digitize** it: record a whole side, let the plugin find the
tracks, fix them in a waveform editor, fill in titles and cover art from MusicBrainz and export a tagged FLAC
album straight into your music library.

**Discussion and support:** [Lyrion forum thread](https://forums.lyrion.org/forum/user-forums/3rd-party-software/1845126-announce-audioin-listen-to-and-digitize-vinyl-and-cassettes-with-lms) · Bug reports: [GitHub issues](https://github.com/nas963/lyrion-audioin-plugin/issues)

![The Audio In page](docs/page.png)
<sub>The plugin page: input meter, listening, recording, the album with the release's track list, and the track editor. The album cover is blurred for copyright reasons.</sub>

- [What you need](#what-you-need)
- [Install](#install)
- [First setup: input and level](#first-setup-input-and-level)
- [Listening](#listening)
- [Digitizing a record or a cassette, step by step](#digitizing-a-record-or-a-cassette-step-by-step)
- [The track editor](#the-track-editor)
- [Export, move to library, delete](#export-move-to-library-delete)
- [Control from a phone or a remote](#control-from-a-phone-or-a-remote)
- [Experimental: software phono EQ (RIAA)](#experimental-software-phono-eq-riaa)
- [Settings](#settings)
- [Tips](#tips)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)

## What you need

- **Lyrion Music Server on Linux** (Debian, Ubuntu, Raspberry Pi OS or similar, with systemd). Windows and macOS
  servers are not supported.
- **A sound card with a line input** on the server: a USB audio interface (Behringer, Focusrite, Lexicon, ...),
  a USB ADC or a HAT. Anything that ALSA sees as a capture device works. The plugin offers only the inputs and
  sample rates the card really has.
- **A turntable needs a phono preamp** (RIAA). Connect the preamp output, or the line output of the
  turntable if it has a built-in preamp, to the line input of the card. Do not connect a turntable directly to
  a line input: the level is far too low and the sound is not equalized.
- Debian packages `alsa-utils` and `flac` (the install script tells you if they are missing).

## Install

On the Lyrion server:

```
curl -fsSL https://github.com/nas963/lyrion-audioin-plugin/releases/latest/download/get.sh | sudo bash
```

The script downloads the package, checks its checksum, installs the plugin, adds the `squeezeboxserver` user to
the `audio` group and creates `/run/audioin`. Lyrion is stopped while the script runs and started again after.

You need the script only once. It also adds the repository
`https://nas963.github.io/lyrion-audioin-plugin/repo.xml` to Lyrion, so from then on Lyrion updates the plugin
itself, like any other (Settings → Plugins).

**Without the script:** in Settings → Plugins add the repository
`https://nas963.github.io/lyrion-audioin-plugin/repo.xml` at the bottom of the page, enable AudioIn and restart
Lyrion. Then, once on the server:

```
sudo apt install alsa-utils flac
sudo usermod -aG audio squeezeboxserver && sudo systemctl restart lyrionmusicserver
```

The plugin page is **Extras → Audio In** in the classic web interface, an **Audio In** item on the Material Skin
home screen, or directly `http://<server>:9000/plugins/AudioIn/index.html`.

## First setup: input and level

1. Open **Settings → Plugins → Audio In**. Choose the **input device** (the card by name), the **inputs**
   (a stereo pair, or one mono input sent to both channels) and the **resolution**. Only what the card supports is
   offered. Recordings are always 24-bit FLAC. Save.
2. Open the plugin page, play something loud on the source and press **Open input** (or just start
   listening). The **meter** shows the peak level of each channel.
3. Set the input gain on the card (or the output level of the preamp/deck) so that the **loudest parts stay
   around -6 to -3 dBFS**. Red means too loud: anything at 0 dBFS is clipped and cannot be repaired later. Too
   low (peaks around -20 dBFS) only wastes a little dynamic range, so when in doubt, stay a bit lower.

If the meter stays at the noise floor (around -100 dBFS) while the source plays, the wrong input pair is
selected, the gain is all the way down, or the cable goes into an input the card does not send over USB.

## Listening

Choose a **player** and press **Listen**. The player plays the input live, a few seconds behind it (the
*listening delay*, 3 s by default, plus the player's own buffer). While the player plays the input the button
reads **Stop**; it stops the player (a recording goes on).

- **Pause is a real pause (timeshift).** While the player is paused the input keeps being recorded into a
  buffer (10 minutes by default). Play continues exactly where it stopped, not live.
- **Back to live** drops the delay and jumps to the current input.
- **Now playing**: the live input has no duration, so Material and the Cast screen show only the elapsed time.
  For a Vinyl or Cassette album the picture is a spinning record or cassette with the album cover as its label
  (it stands still while the player is paused); other albums show their cover.
- The volume slider next to the player sets that player's volume (the same as its own controls).
- Several players can listen at the same time, also while you record.

## Digitizing a record or a cassette, step by step

The idea: **record a whole side in one go, split it into tracks later.** You never have to stand next to the
turntable and press buttons between tracks.

1. **New album.** In the **Album** card choose the **source** (Vinyl, Cassette, Radio, Live, Other) and write
   the **artist** and **album title**. Press **New album** (or **Save** to change the current one). The source
   decides the side names (A, B, C... for vinyl and cassettes) and the MEDIA tag.
2. **MusicBrainz (optional, recommended).** Press **Find on MusicBrainz** and **Use** the release you have
   (vinyl releases are listed first; the catalog number from the sleeve helps you pick the right one). The
   plugin takes the track titles, the sides and track lengths, and the cover. You can do this now or after
   recording: recorded sides are analyzed again when a release is applied. If nothing matches the names exactly,
   close matches are shown (small spelling mistakes are forgiven), and when MusicBrainz is busy the plugin
   keeps trying for about 25 seconds. The release's track list is then shown in the Album card, side by side
   (A | B), with each side marked recorded or not.
3. **Record side A.** Choose the side in **Side / part** and press **Record**, then lower the needle (or press
   play on the deck). The 5 seconds before the click are included, so the start is never lost. Listen on a
   player while recording if you like.
   - **New track (marker)** while recording says "a new track starts here". The marker goes where you **hear**
     it on the listening player, not where the button was pressed, so it can be set by ear. Markers are
     optional: pauses between tracks are found anyway. They help where tracks run into each other.
   - **Pause** pauses the recording (for example to clean the stylus); the pause is noted as a track boundary.
   - **Stop** ends the recording of the side.
4. **Next side.** Press **Next side**, turn the record over and press **Record** again.
5. **Check the tracks.** When a side is stopped the plugin suggests the tracks. Open them with **Edit tracks**
   (see [the track editor](#the-track-editor)), correct what is needed and press **Save tracks**.
6. **Export** and **Move to library** (see [below](#export-move-to-library-delete)).

Each recording has its own row in the Album card: **Edit tracks**, the **side** it belongs to, and **Delete**.
If a recording was made under another name than the release uses (for example part "1" of an "Other" album,
before the release was chosen), choose the right side there and the release's tracks and titles are applied to
it. When a release with sides A/B is applied, such recordings move to the free sides by themselves (1 to A,
2 to B). **New album** starts an empty album; it is not possible while recording.

How the tracks are found: the plugin measures the noise floor of the side (lead-in groove, run-out, gaps), and
every pause of at least 1 s below it is a candidate boundary (clicks and quiet passages inside a track do not
split it). A marker moves onto a pause within 8 s. With track lengths from MusicBrainz the plugin picks the
boundaries that fit the lengths best; where there is no pause (tracks that run into each other) the boundary is
placed by the expected length and shown in orange, so you know to check it. If the recording holds only part of a
side, only the tracks that start in it are made, and a track cut off at the end is marked **cut** and not exported
unless you check it.

## The track editor

![Track editor](docs/editor.png)

The waveform shows the whole side; red lines are track boundaries (orange: placed by the expected length, check
it), green triangles are your markers.

**Mouse**
- Click the waveform: set the cursor.
- Click a boundary: select it. Drag it: move it.
- Magnifier buttons: zoom in and out (the selected boundary stays in view).

**Keyboard** (click the waveform first)
- **Left / Right**: move the selected boundary by 1 s, with **Shift** by 0.1 s.
- **Space**: listen around the selected boundary.

**Table**
- **Start** and **Length** can be typed (`m:ss.s`, for example `3:05.2`). Typing a length moves the end of the
  track, so the lengths printed on the sleeve can be entered directly. Up/Down arrows in these fields move the
  boundary too. The waveform and the table always follow each other.
- **Keep** decides which tracks are exported.
- ▶ plays the start of the track (from 3 s before) on the selected player; it stops by itself after 10 s, or
  with the stop button.
- The arrow button merges a track with the previous one. **Split at cursor** adds a boundary at the cursor.
- **Suggest tracks again** runs the analysis again (unsaved changes are lost, the editor asks first).

**Save tracks** stores the boundaries, titles and checkmarks on the server, so you can continue later; nothing is
written to the library. Unsaved changes are marked with `*` on the button. The editor reports every result and
error below the table.

## Export, move to library, delete

**Export album** saves the tracks and writes the checked ones as FLAC files into a new album folder in the
recordings folder:

```
AudioIn-Rips/<Artist>/<Album> (<year>) [24-96]/NN - Title.flac
```

The cut is sample-exact and the audio is not changed. Tags: title, artist, album artist, album, track number and
total, date, MusicBrainz IDs, MEDIA and, for vinyl, VINYLTRACK (A1, B3...); the cover is embedded and saved as
`cover.jpg`. Exporting again creates a new folder with ` (2)` instead of overwriting.

**ReplayGain** (on by default): after the tracks are cut, `metaflac --add-replay-gain` runs once over all tracks of
the exported album, so the album gain is right even for a record recorded side by side. If metaflac is missing or
the tracks have different sample rates, it is skipped and the reason is written to the album's `audioin.log`; the
export itself never fails because of it.

**Move to library** (in the editor after an export, and in the Album card) asks where the album goes: the main
music folder (for example `CD`, `HiRes`, `Vinyl` if you keep them separate), then the artist folder (existing or
new), and the album folder name. **Nothing in the library is ever overwritten**: if a folder with that name
exists, the move is refused and nothing changes. On another disk the album is copied into a hidden folder first
and renamed when complete, so Lyrion never sees half an album. Lyrion then scans only that folder.

**Delete** (next to an export that is still in the recordings folder) removes the exported files to free space.
The recording itself stays, so the album can be exported again. Albums that are already in the library are never
deleted by the plugin.

**Delete** next to a recording removes that recording, and **Delete** next to an album in the Recordings list
removes the album with all its recordings (both ask first). Exported albums and the library are not touched.

The recordings of each album (one FLAC per side) are kept in the hidden `.sessions` folder in the recordings
folder.

## Control from a phone or a remote

The **Audio In** menu in the apps (Material Skin, iPeng, Squeezer, ...) has Listen, Back to live, Record,
New track (marker), Pause, Stop and Next side, so a record can be recorded and marked from the listening chair.
Material Skin also gets an **Audio In** item on its home screen that opens the plugin page.

## Experimental: software phono EQ (RIAA)

For a turntable connected to the card **without a phono preamp**. The **Phono EQ** choice in the Input card applies
the RIAA playback curve in software, right after the card, so listening, the meter and recordings all get the
corrected sound. **RIAA + rumble filter** also cuts below about 20 Hz (the IEC curve).

This is experimental, and the hardware limits are real:

- A cartridge gives only a few millivolts. The card input must add about **40 dB of clean gain**: a quiet
  mic or instrument preamp, ideally with a 47 kOhm load for an MM cartridge. A normal line input is far too weak,
  and a noisy preamp stays noisy. A dedicated phono preamp will usually sound better.
- The flat signal has much stronger treble and clicks than an equalized one: keep the input gain lower than usual
  and watch the meter.
- It is pure Perl and costs CPU: about 20% of one core at 44.1 kHz on a small Intel machine, roughly twice that
  at 96 kHz.
- It cannot be changed while recording, and the recording keeps the corrected sound (the curve cannot be
  changed afterwards).

Leave it **Off** with a phono preamp, a cassette deck or any other line source, or the sound gets dull and boomy.
A change is heard after the listening delay (a few seconds), like any other change at the input.

## Settings

| Setting | Default | Meaning |
|---|---|---|
| Source | Sound card | or a test file (to try the plugin without a card) |
| Input device | - | the card by name (`hw:CARD=...,DEV=...`) |
| Inputs | Stereo 1-2 | a stereo pair, or one mono input in both channels |
| Resolution | 96 kHz | only rates the card supports; always 24-bit |
| Default source type | Vinyl | side names and MEDIA tag of new albums |
| Pre-recording | 5 s | a recording starts this much before Record is pressed |
| Listening delay | 3 s | players start this far behind the input (absorbs clock differences) |
| Marker reaction time | 0.5 s | used when nobody listens through a Lyrion player |
| Timeshift buffer | 10 min | RAM, about 35 MB per minute at 24/96 |
| Close input after | 10 min | of inactivity; a closed input frees the card |
| FLAC compression | 5 | 0-8, only size and speed, never the sound |
| Resolution in the folder name | on | `[24-96]` at the end of the album folder |
| ReplayGain on export | on | track and album gain tags, computed over the whole album |
| Recordings folder | `/var/lib/squeezeboxserver/AudioIn-Rips` | recordings and exported albums before the move |

## Tips

- **One card as input and DAC.** Many USB cards use one clock for input and output. The plugin keeps the input
  open only while listening, recording or showing the meter; during that time a player on the same card cannot
  play a file at another sample rate. For zero-latency monitoring while recording, use the card's own direct
  monitor.
- **Sample rate.** 96 kHz is plenty for vinyl; 48 or 44.1 kHz is fine for cassettes and radio and takes half the
  space.
- **Clean first.** Clean the record and the stylus before recording; clicks are not removed by the plugin.
- **Half a side.** Recording only part of a side is fine: tracks that are not in the recording are left out, and
  a track cut at the end is not exported unless you check it.
- **Lengths from the sleeve.** If MusicBrainz does not have your release, type the lengths from the sleeve into
  the Length column, top to bottom, and check the boundaries by ear with ▶.

## Troubleshooting

| Problem | What to check |
|---|---|
| The meter shows nothing | Settings → Audio In: device and inputs; the gain on the card; is the source playing |
| "The sound card is used by another program" | another player or program has the card open; stop it, or set a different input device |
| Rate not supported | choose a resolution the settings page offers for that card |
| Listening is late | the listening delay (3 s) plus the player's buffer; lower the delay in the settings if your network is stable |
| Wrong track boundaries | check orange boundaries first; move them with the arrow keys and ▶; markers help where tracks run together |
| Move to library refused | a folder with that name exists in the chosen place; pick another name or folder |

The plugin log is in the Lyrion server log (Settings → Advanced → Logging, `plugin.audioin`). Each exported
album also gets an `audioin.log` with the boundaries and the commands used.

## Uninstall

```
curl -fsSL https://github.com/nas963/lyrion-audioin-plugin/releases/latest/download/get.sh | sudo bash -s uninstall
```

Removes the plugin, `/etc/tmpfiles.d/audioin.conf` and the AudioIn block from Material's `custom.js` (the rest of
the file is untouched). Recordings and albums (AudioIn-Rips) stay.

Integration into Audio$OS: [INTEGRATION.md](INTEGRATION.md).

## License

GPL-2.0, see [LICENSE](LICENSE).
