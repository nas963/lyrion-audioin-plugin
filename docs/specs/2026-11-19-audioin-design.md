# AudioIn (Audio input) - design

Date: 2026-11-19. Status: design proposal, waiting for the user's review. The code does not exist yet.

## 1. Goal and scope

A Lyrion (LMS 9.1.x) plugin **AudioIn** (`Plugins::AudioIn`, "Audio ulaz" in the Serbian UI) for an **analog source**
connected to the line input of an AD converter (a USB sound card, Class Compliant): a turntable through a phono
preamp, a cassette deck, a tuner, an instrument... The source cannot be controlled, so the plugin controls
**the sound from the input**:

1. **Listening** to the sound from the input on any Lyrion player, with a real pause (timeshift).
2. **Recording** (a record or cassette side, a broadcast, a gig) into one file, with track **markers**
   placed during the recording.
3. **Editing and cutting** after the recording: an automatic proposal of track boundaries, manual correction,
   a choice of tracks to keep, metadata from the internet, export to FLAC (one track = one file).

The target system is Audio$OS (Debian 13 trixie, Perl 5.40, read-only root). Development on the development server
(Ubuntu 24.04, LMS 9.1.1, Material Skin), the same as for AudioCD. The architecture and conventions are taken from
AudioCD (a helper process for the hardware, `Jobs.pm`, `Naming.pm`, `Library.pm`, the Material bridge, `strings.txt` EN/SR).

### User decisions

| Question | Decision |
|---|---|
| Sources | **any analog source** on the line input of the AD card: a turntable (through a phono preamp; RIAA is not the plugin's job), a cassette deck, a tuner, an instrument... The plugin is not tied to the turntable |
| Controlling the source | impossible; the plugin controls only the flow of sound from the input |
| Recording method | the whole recording (a record/cassette side, a broadcast...) into one file + markers; cutting and choosing tracks afterwards |
| Format | FLAC, **24 bit / 96 kHz** by default (other resolutions by choice) |
| Same card as the DAC | **yes**, if the card has both AD and DA; the design must support it (section 2) |
| Folder for recordings | `AudioIn-Rips` (the name follows the plugin name, like `CD-Rips`) |
| Album folder name | with a resolution tag, without the source type: `<Album> (<year>) [24-96]` |
| Platform | Linux only (like AudioCD) |
| Hardware | the card is not bought yet: development and tests go without it (section 12) |
| Name | **AudioIn** (`Plugins::AudioIn`, UI "Audio ulaz" in Serbian); folder `AudioIn-Rips` |

### Out of scope (first version)
- Sound processing: click removal, noise reduction, equalization, normalization. The recording is bit-identical
  to what the AD converter gives (cuts are at a sample boundary, no lossy re-encoding).
- Several inputs at once (one device and one stereo pair).
- Controlling the card's gain (the gain is set with a knob on the card; the plugin gives a level meter).
- Windows.

## 2. Constraints

- Pure Perl and modules LMS ships, no CPAN XS modules. Perl 5.38 and 5.40.
- External tools (Debian trixie): `arecord` (`alsa-utils`), `flac`, `metaflac`, `curl` (only for notify,
  optional). No `sox`/`ffmpeg` in the first version.
- **Recording must not lose samples.** Capture is not RT, but not `nice 10` like a rip either:
  `arecord` runs with `nice 0`, a large ALSA buffer (2 s), outside `audio.slice`. Encoding, analysis and export
  run with `nice -n 10 ionice -c3` (through `Jobs::low_prio`).
- **The card is exclusive while the input is open** (`hw:` device). The input opens only when needed
  (listening, recording, meter) and closes after inactivity (10 min by default).
- **The same card as input and DAC (a supported case)**: many USB cards (MOTU M2, Scarlett...) have one
  clock for AD and DA, so input and output must run at the same rate. Rules:
  - the input is open only while listening, recording or the meter runs; otherwise it is closed and the local player
    plays bit-perfect at each file's native rate;
  - listening to the source on the same card is always at the input rate (96 kHz), so there is no conflict;
  - a conflict exists only when the input is open (e.g. recording) and the local player plays a file at another rate.
    Then the plugin **does not stop the recording**: the player gets an error, and the page and the player get the message
    "the input is open at 96 kHz". An option for later: during recording the plugin temporarily turns on
    resampling of the local player to the input rate;
  - for listening without delay during recording, the recommendation is the card's own **direct monitor**
    (a button/switch on MOTU, Scarlett, Audient...): the sound goes straight from the input to the card's output, without LMS;
  - in the settings, mark that the card is also the local player's output (automatic suggestion: the same card
    name in `squeezelite -o`), so that the messages are correct.
  Cards with independent clocks and a separate DAC do not have these limits.
- Paths are not hard-coded (a chain like AudioCD's): setting → `AUDIOIN_RIPS_DIR` from
  `/etc/audioos/audioos.conf` → `/usr/local/lib/audioos/defaults.conf` →
  `/var/lib/squeezeboxserver/AudioIn-Rips`.

## 3. Architecture

```
 source (turntable+phono preamp, cassette deck, tuner...) → AD card (USB)
                                     │ ALSA hw:CARD=<id>
                                     ▼
            arecord (nice 0, raw PCM on stdout, 2 s buffer)
                                     │
                                     ▼
 ┌──────────────── audioin-capture (helper process, child of LMS) ───────────────┐
 │  ring (timeshift) in RAM/on disk     ── level meter (peak/RMS every 100 ms)    │
 │        │                    │                                                  │
 │        │ readers (tap)      └── recorder: PCM → flac (nice 10) → <take>.flac   │
 │        ▼                                  + <take>.peaks + <take>.json         │
 │  unix socket /run/audioin/tap.sock                                             │
 └───────────────────────────────▲────────────────────────────────────────────────┘
        stdin/stdout JSON lines  │ (commands / events, like audiocd-drive)
                                 │
 Plugin.pm ── CaptureClient.pm ──┘
   ├── ProtocolHandler.pm (audioin://live) + custom-convert.conf (tap | flac/pcm)
   ├── Session.pm   (album: source type, parts, takes, markers, metadata; JSON on disk)
   ├── Analyze.pm   (silence detection from .peaks, boundary proposal, alignment with durations)
   ├── Export.pm    (cutting: flac --skip/--until, tags, cover) ── Jobs.pm
   ├── Metadata/    (MusicBrainz text search, Discogs optional, Cover Art Archive)
   ├── Naming.pm, Library.pm, Config.pm, Jobs.pm   (taken from AudioCD)
   ├── Web.pm + HTML (page: controls, meter, waveform editor)
   ├── Menu.pm (an item with the plugin name for the apps), MaterialBridge.pm
   └── Settings.pm
```

Pure units without LMS (tested on their own): the ring and readers, the `arecord` message parser, the meter,
`Analyze`, cut computation (samples ↔ time), `flac`/`arecord` arguments, `Session` (de)serialization,
`Naming`, `Config`, MusicBrainz parsing.

### Why a separate process
The same as `audiocd-drive`: LMS is a single-threaded event loop. Reading 576 KB/s (24/96) without a break, the ring,
the meter and the recorder must work even when LMS is busy (scanning, slow HTTP). If LMS dies, EOF on stdin
stops the helper, and an open take is closed properly (the FLAC is valid up to the last block).

## 4. Capture (`audioin-capture`)

### Device and format
- The device is chosen by **card name**, not index: `hw:CARD=<id>,DEV=0` (the USB index changes after a
  restart). The list comes from `/proc/asound/cards` + `arecord -l`.
- Supported formats and rates: `arecord -D <dev> --dump-hw-params` (parsed). The settings offer
  only what the card really supports: 44.1/48/88.2/96/176.4/192 kHz, S24_3LE /
  S32_LE / S16_LE. Internally everything is kept as 24 bit (S32_LE with 24 significant bits is cut without loss;
  a check whether the lower bits really are zero is logged).
- Default: 24 bit / 96 kHz. 192 kHz is available, but the UI warns about the file size.
- **Channels**: a card can give more than 2 capture channels (e.g. 4 inputs). `--dump-hw-params` gives the number
  of channels; in the settings a stereo pair is chosen (1-2, 3-4...) or a mono input doubled into both channels (guitar,
  microphone). As many channels as the device asks for are captured, and the helper process keeps only the chosen pair.
  Some cards give the pairs as **separate ALSA devices** (Lexicon Omega: `hw:CARD=Omega,DEV=0` and `DEV=1`,
  2 channels each): choosing the input is then choosing the device, so the list in the settings shows "card / device / pair".
- Command: `arecord -D <dev> -f <fmt> -r <rate> -c <channels> -t raw --buffer-time=2000000 -q`.
  `stderr` is read: `overrun!!!` messages become `xrun` events with a position in samples.

### Timeline
All positions are **the sample (frame) number since the input was opened** (64-bit). Takes, markers, readers and the meter
use the same axis, so there is no rounding to seconds. On every xrun or reopening of the device
a new axis starts (a new `epoch`), and a take in progress gets a break mark at that place.

### Ring (timeshift)
- A circular buffer of raw PCM. Size in minutes (10 min by default; 24/96 ≈ 345 MB).
- Location: `/run/audioin` (tmpfs) if there is room, otherwise `/dev/shm`, otherwise the LMS cache on disk
  (the same choice algorithm as AudioCD's Play cache). On disk, one preallocated file is used.
- It serves: pausing the listening, **pre-roll** (a take can start up to 30 s before "Record" is pressed,
  5 s by default, so the needle drop is not missed) and readers that lag behind.

### Level meter
Every 100 ms: peak and RMS per channel (dBFS), the number of full-scale samples (clipping) and a 3 s `peak hold`.
Sent only while someone is watching (the page asks for the meter; it turns off after 30 s without a request).
On the page: two bars, marks at -6 and -1 dBFS, a red warning and a clipping counter for the take in progress.

### Protocol (JSON lines, like `audiocd-drive`)
```
stdin:  {"cmd":"open","dev":..,"rate":..,"fmt":..,"ring_min":..}  {"cmd":"close"}
        {"cmd":"meter","on":1}
        {"cmd":"rec_start","id":..,"path":..,"preroll_s":..}  {"cmd":"rec_pause"}  {"cmd":"rec_resume"}
        {"cmd":"rec_stop"}  {"cmd":"marker","id":..,"pos":N|null}
        {"cmd":"status"}  {"cmd":"quit"}
stdout: {"ev":"opened","epoch":..,"rate":..,"fmt":..}  {"ev":"closed","err":..}
        {"ev":"meter","pos":N,"pk":[..],"rms":[..],"clip":N}
        {"ev":"rec","state":"rec|paused|stopped","id":..,"frames":N}
        {"ev":"xrun","pos":N}  {"ev":"device_lost"}  {"ev":"error","err":..}
```
The readers (taps) do not go through this channel but through a unix socket (next section).

## 5. Listening (`audioin://live`)

### Sound path
- The playlist gets one item `audioin://live`. `ProtocolHandler.pm` registers it as a separate
  format `ain` (raw PCM from the input, known rate/bits).
- `custom-convert.conf` in the plugin defines the conversions (LMS chooses by player):
  ```
  ain flc * *   [audioin-tap] $FILE$ | [flac] -cs --totally-silent -0 --endian=little --sign=signed --channels=2 --bps=24 --sample-rate=$SAMPLERATE$ -
  ain pcm * *   [audioin-tap] $FILE$
  ```
  `audioin-tap` (a Perl script in the plugin's `Bin/`) connects to `/run/audioin/tap.sock`, sends
  the start position and prints PCM on stdout. Squeezelite gets lossless FLAC; UPnPBridge gets PCM/WAV
  by its own rules. No resampling: a player that does not support the input rate gets LMS's
  standard conversion (or recording/listening happens at 48/96 kHz).
- **Check in phase 0** (the LMS source on the server): whether LMS loads `custom-convert.conf` and `Bin/` from
  the plugin folder for this case (the WaveInput plugin does it the same way) and how `$SAMPLERATE$`
  is passed for a remote item. Fallback if it does not work: the helper process gives an HTTP stream at
  `127.0.0.1:<port>/live.flac`, and the handler inherits `Slim::Player::Protocols::HTTP`.

### Pause = timeshift
- Pausing on the player (from any app) stops reading from the pipe; `audioin-tap` blocks
  on writing, and its position in the ring stands still. Play continues exactly where it stopped.
- If the lag exceeds the ring: the reader jumps to the oldest available sample and the page shows
  "The pause was longer than the buffer (N min)".
- The **"Live"** button (page and menu): restarts the item at the edge of the ring (lag = the initial one).
- The page shows the lag ("-2:35 behind live").
- Seeking back within the ring (e.g. -30 s) is possible as a later addition; not in the first version.

### Delay and clock drift
- The reader does not start at the very edge, but **3 s behind live** (a setting). That covers the clock difference between the AD
  card and the player's DAC: at a 50 ppm difference, a 3 s reserve lasts ~16 h. If the AD is faster, the lag
  grows slowly (harmless, limited by the ring).
- The total delay from needle to speaker = 3 s + the player buffer (usually 1 to 3 s). For a record that is acceptable;
  for direct listening without delay the amplifier is used, and the plugin only records.
- Item metadata: "Audio input" + the card name, or the artist/album/cover if an album is already chosen
  in the session; type `FLAC`, the input rate/bits. Unknown duration (an endless stream).

## 6. Recording

### Session = album or recording
A session is one whole that becomes one album: metadata, cover, **source type** and a list of **parts**.
Each part has one or more **takes**; a take is one uninterrupted FLAC file.

| Source type | Parts | MEDIA tag | Metadata search |
|---|---|---|---|
| Record | sides A, B, C... | `12" Vinyl` (7"/10" by choice) | MusicBrainz, format Vinyl |
| Cassette | sides A, B | `Cassette` | MusicBrainz, format Cassette |
| Tuner / radio | one part (broadcast) | `Radio` | no (manual entry) |
| Live / instrument | one or more parts (sets) | none | no (manual entry) |
| Other | free part names | by choice | MusicBrainz without a format filter |

The source type only changes the defaults (part names, tag, search filter); the recording flow,
analysis and export are the same for all. A setting "default source type" (e.g. Record).
The session is kept in `AudioIn-Rips/.sessions/<session>/session.json`, the takes next to it (the same file system as
the export, so moving is a `rename`).

### Controls
| Button | What it does |
|---|---|
| **Record** | a new take for the chosen side; starts `preroll` seconds before the press (from the ring) |
| **Pause / Resume** | stops/continues writing into the same file; what plays during the pause is not written; the join becomes a marker of type `pause` (a track boundary by default) |
| **Marker** ("New track") | adds a track boundary at the current place (see the compensation below); recording goes on without a break |
| **Stop** | closes the take; the part moves to the "to edit" state and the analysis starts |
| **Next part** | Stop + choosing the next part (side A → B ...), one click while the record or cassette is turned over |

The user's original idea ("split" without a pause into a new file) stays as the **Marker** button: the boundary is
sample-exact and lossless, and the physical cut happens at export, when the boundary can also be checked.

### Delay compensation for a marker
The user presses Marker when they **hear** the start of a track, and that is 4 to 6 s after the needle (section 5):
- if listening through a Lyrion player: `position = reader_start + played_on_player × rate`
  (LMS knows `songElapsedSeconds` for `audioin://live`), accuracy about 0.1 to 0.3 s;
- if listening directly through the amplifier: `position = now - reaction` (a setting, 0.5 s by default).
The analysis (section 7) moves every manual marker to the nearest pause within ±8 s, if there is one.

### Writing
- PCM from the ring → `flac -5 --force-raw-format ... -o <take>.flac.part -` (nice 10). The output is a file, so
  `flac` writes STREAMINFO (duration, MD5) at the end. Renamed to `.flac` after Stop.
- In parallel, `<take>.peaks` (min/max/RMS per 10 ms, binary, ~15 KB per minute) and `<take>.json`
  (markers, xruns, clipping, epoch, start sample) are written.
- An interruption (LMS restart, the card disappearing): `flac` gets EOF and closes the file; the take stays
  usable up to the break, marked "interrupted".
- Before the start: a free space check for the estimated part length (30 min by default;
  24/96 FLAC ≈ 1.3 GB/h). During recording a warning below 1 GB, Stop below 200 MB.
- No automatic start or end in the first version. Later: an automatic Stop after N seconds of
  silence/run-out groove sound.

## 7. Analysis and editing

### Automatic boundary proposal (`Analyze.pm`)
From `.peaks` (10 ms windows):
1. **Noise floor**: the median RMS in the first 2 to 4 s after the take starts (the lead-in groove for a record, the leader tape for a cassette) and at the end; silence threshold
   = noise floor + 6 dB (configurable), but not higher than -45 dBFS.
2. **Pauses**: an unbroken run of windows below the threshold lasting ≥ 1.0 s (configurable); single clicks
   (short spikes < 30 ms) are ignored.
3. **Start and end of the music**: the first and last window above the threshold + 1 s.
4. **Boundary** in a pause: 0.5 s before the start of the next track (the previous track keeps its fade-out and part of the silence);
   configurable: "middle of the pause".
5. **Alignment with metadata**: if a release with track durations for that side is chosen, the boundaries
   are picked so that the durations fit best (dynamic programming over the candidate pauses). Silent
   track transitions (live albums, mixes) thus get a boundary even without a pause, marked "estimate".
6. Manual markers from the recording take precedence; the analysis only moves them to a pause within ±8 s.

### Editor (page)
- Waveform of the whole part (from `.peaks`), zoom, draggable markers, the silence threshold shown.
- Track list: position (A1, A2...), start, duration, title, **"Keep" (checked)**. An unchecked track
  is not exported: this replaces "skip a track with a pause" from the original idea.
- "Listen from the marker": plays the take on the chosen player from 3 s before the boundary (the take is a plain FLAC,
  a `file://` playlist with seek), so the boundary can be checked by ear.
- Trimming the start (needle drop, leader tape) and the end (run-out groove, tape hiss) shows as the first/last boundary.
- Warnings on a track: clipping, an xrun within the track's range, an "estimate" boundary.

## 8. Metadata

- **MusicBrainz text search** (artist + album, optionally catalog number/barcode):
  `GET /ws/2/release?query=...&fmt=json`, a format filter by source type (`Vinyl` 12"/7"/10", `Cassette`; no filter for "Other"), then
  `GET /ws/2/release/<mbid>?inc=recordings+artist-credits+release-groups+media`. MusicBrainz gives
  record and cassette sides as positions `A1`, `B2`... and durations, which feeds the alignment (section 7).
  User-Agent `AudioIn/<version> ( <repo URL> )` and at most 1 request/s, like AudioCD.
- **Cover**: Cover Art Archive (`front-500`, fallback release-group), or a manually loaded image.
- **Discogs** (optional): the search needs a personal token (a setting). Without a token it is not used.
- Manual entry is always possible (artist, album, year, tracks per part).
- Metadata can be chosen before, during or after the recording; while listening it is shown on the player.

## 9. Export

- For every checked track: `flac -d -c --skip=<sample> --until=<sample> <take>.flac | flac -<level> ... -o <track>.flac`
  with tags. The cut is sample-exact, the audio is bit-identical to the source. (A variant without decoding is not
  possible because FLAC blocks do not follow track boundaries.)
- A track that spans a recording pause (a `pause` marker) is exported as a join of both parts.
- Names (`Naming.pm` from AudioCD): `AudioIn-Rips/<Artist>/<Album> (<year>) [24-96]/NN - <Title>.flac`
  (the tag in brackets is configurable/can be turned off). An existing folder → ` (2)`.
- Tags: TITLE, ARTIST, ALBUM, ALBUMARTIST, TRACKNUMBER, TRACKTOTAL, DATE, MEDIA (by source type, section 6),
  DISCNUMBER/DISCTOTAL for several records/cassettes, MusicBrainz IDs, the position on the side (A1...) when it exists. The resolution tag in the folder name is configurable (on by default).
  Optional ReplayGain (`metaflac --add-replay-gain`, only if all tracks have the same rate).
- Next to the files: `cover.jpg`, `<Album>.log` (device, format, date, peak level, clipping, xruns,
  boundaries in samples).
- After export: "Move to library" + folder scan (`Library.pm`), the same as AudioCD.
- The part takes are kept until the user deletes them (a setting: delete after a successful export, off),
  so they can be cut again.

## 10. User interface

- **Page** `/plugins/AudioIn/index.html` (static HTML + JS, JSON-RPC `["audioin", ...]`):
  - header: card, format, input state, level meter;
  - listening: player, Listen / Live / Stop, lag;
  - recording: session (album, source type), part, Record / Pause / Marker / Stop / Next part, time, size,
    clipping, number of markers;
  - a list of sessions and parts with their state (recording / to edit / exported), the editor (section 7),
    export and progress, history.
  - Commands: `status`, `open`, `close`, `listen`, `live`, `rec_start`, `rec_pause`, `rec_resume`,
    `rec_stop`, `marker`, `session_new`, `session_edit`, `lookup`, `select_release`, `analyze`,
    `markers_set`, `export`, `cancel`, `move`, `delete_take`, `history`.
  - Refresh: the meter through short polling (250 ms while the page is visible), the rest 1 to 2 s while
    recording, otherwise 10 s.
- **Menu** with the plugin name (My Music/Extras, for the apps and Material): Listen, Live, Record, Marker,
  Pause recording, Stop recording. Recording and markers are thus available from a phone without the page.
- **Material**: `MaterialBridge.pm` (like AudioCD): an item that opens the page in a dialog.
- **Settings**: device (card list), rate and bits (only the supported ones), ring size,
  pre-roll, reader lag, marker reaction, pause threshold and minimum duration, boundary position,
  folder for recordings and for the library, FLAC level, resolution tag in the folder name, ReplayGain,
  Discogs token, closing the input after inactivity.
- Texts in EN and SR (`strings.txt`).

## 11. Errors

| Situation | Behavior |
|---|---|
| The card is not connected | state "no device", a retry every 5 s, a message with the card name |
| Device busy (another program, squeezelite on the same card) | a message saying who holds the device (`/proc/asound/card*/pcm*c/sub0/status`, `fuser`) |
| Rate not supported / conflict with the output on the same card | a message with the supported rates |
| No permission | instructions: `squeezeboxserver` in the `audio` group |
| xrun (lost samples) | a mark in the take and on the track, a warning in the log; recording continues |
| The card disappears during recording | the take is closed as "interrupted", the input waits for the card |
| Clipping | a live counter and warning; after the take, the tracks are marked |
| No room | a check before the start and during recording (section 6) |
| Ring exceeded during a pause | the reader jumps to the oldest sample, a message |
| No internet | manual metadata entry, "Try again" |

## 12. Development and tests without the card

The card does not exist yet, so the whole chain must be developed and checked without it:

1. **Source from a file**: `audioin-capture --source <file.flac|wav> --realtime` reads a file instead of
   `arecord`, at the same pace as a real input. Everything above `arecord` (ring, meter, recorder, tap, listening,
   markers, analysis, export) is tested this way.
2. **ALSA loopback** (`snd-aloop`) on the development server, if `modprobe` is available (needs root, once):
   `aplay` plays a file into `hw:Loopback,0`, the plugin records from `hw:Loopback,1`. This also checks the real
   path through `arecord`, `--dump-hw-params`, xruns and the device disappearing.
3. **Synthetic record** (a generator in `tools/`, kept in `tests/fixtures/` in short form): tracks
   (tone/noise with an envelope), pauses of 1 to 4 s, surface noise (-55 to -60 dBFS pink noise), clicks, lead-in and
   run-out grooves, one silent transition without a pause. Known boundaries → an `Analyze` accuracy test (±50 ms).
4. **Lexicon Omega** (the user has one): a real card for development, connected to Audio$OS, recognized without drivers (USB 1.1 full speed):
   capture and playback on two stereo devices (DEV 0 and 1), S16_LE or S24_3LE, only 44.1/48 kHz,
   and also a DA. It is used to check the whole path through `arecord`, channel choice, meter, xrun, pulling the
   USB cable and the "same card as input and DAC" case. 96 kHz is checked with a file source and loopback.
5. **Real record recordings**, if the user has any (any existing vinyl rip), to check the silence threshold.

Perl tests (`prove`, without LMS): ring (overflow, several readers, lag), the
`--dump-hw-params` and `arecord` message parser, meter (known signals → dBFS), position and compensation computation,
`Analyze` (synthetic record, alignment with durations), `flac` export arguments (exact `--skip/--until`),
joining across a pause, `Session` JSON, `Naming`, MusicBrainz fixtures (a vinyl release with sides A/B,
a double LP).

When the card arrives: level and noise floor check, xruns under load (library scan + export during
recording), drift (2 h of listening without a break), input/output conflict if the same card is the DAC.

## 13. Phases

| Phase | Content | Needs the card? |
|---|---|---|
| 0 | Check the LMS mechanism (convert + `Bin/` from the plugin, a remote item with endless duration, pause on the pipe); prototype `ain` → squeezelite from a file | no |
| 1 | `audioin-capture` (file source), ring, tap, listening with timeshift, a page with controls | no |
| 2 | Recording (part, pause, marker, pre-roll), `.peaks`, sessions | no |
| 3 | Analysis and editor, export, names, tags, library | no |
| 4 | Metadata (MusicBrainz, CAA, Discogs), alignment with durations | no |
| 5 | `arecord` + loopback, device/format choice, meter, device errors | loopback |
| 6 | Real card: level, xrun, drift, `INTEGRATION.md` for Audio$OS, release | **yes** |

## 14. Delivery

- A separate repo (like `lyrion-cd-plugin`): `src/AudioIn/` (plugin, `Bin/audioin-tap`,
  `custom-convert.conf`), `tests/perl/`, `tools/` (test, deploy, synthetic record generator),
  `packaging/`, README sr/en.
- `INTEGRATION.md` for Audio$OS: packages (`alsa-utils`, `flac`), the `audio` group for `squeezeboxserver`,
  tmpfiles (`/run/audioin`), `AUDIOIN_RIPS_DIR`, a note about the same card as input and DAC, process
  priorities, measurement results.

## 15. Open questions for the user

No open questions. The name is chosen (AudioIn), the decisions are in section 1.
