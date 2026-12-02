# AudioIn for Audio$OS: integration guide

For the Audio$OS session. The AudioIn plugin (Lyrion/LMS 9.1.x) plays and records an analog source from the server's sound card,
splits the recording into tracks and exports FLAC. This file describes what has to go into the ISO, what is expected from the system and how
to check it. Design: `docs/specs/2026-11-19-audioin-design.md`.

## 1. Packages (Debian 13 trixie)

| Package | Tool | Why |
|---|---|---|
| `alsa-utils` | `/usr/bin/arecord` | capturing sound from the card (the `audioin-capture` helper process) |
| `flac` | `/usr/bin/flac`, `/usr/bin/metaflac` | encoding the recording, cutting and exporting tracks, tags and cover |

- Tools are looked up in order: `/usr/bin`, `/bin`, `/usr/local/bin`, then `PATH`.
- For listening, LMS uses its own `flac` from `Bin/` (already in the Lyrion package) and `Bin/audioin-tap` from the plugin.
- The plugin needs no XS module from CPAN and no `python3`.

## 2. Where the plugin is installed

- `/var/lib/squeezeboxserver/Plugins/AudioIn`, owner `squeezeboxserver:nogroup`, folders 755, files 644,
  **`Bin/audioin-tap` 755** (LMS looks for an executable file; the plugin fixes it itself at startup if it is not, but not on a read-only
  layer).
- As with AudioCD: the content of `src/AudioIn/` (or the unpacked `dist/audioin.zip`, folder `AudioIn`) goes into the ISO, in the layer
  that is copied to `/data`. Alternative: `packaging/install.sh` (root).

## 3. System files

| Source | Destination | Mode |
|---|---|---|
| `system/tmpfiles-audioin.conf` | `/etc/tmpfiles.d/audioin.conf` | 644 |

`d /run/audioin 0755 squeezeboxserver nogroup -`: this holds the unix socket of the helper process (`tap.sock`). Without it the plugin
uses `/dev/shm/audioin`, then `/tmp/audioin-<uid>`. There is no udev rule and no systemd service: the helper process is a child of LMS.

## 4. Groups and permissions

- `squeezeboxserver` must be in the `audio` group (`/dev/snd/*` are `root:audio` 660).
- The card is chosen by name (`hw:CARD=<id>,DEV=<n>`), so the order of USB devices does not matter.

## 5. Paths and RAM

- Recordings folder: pref `ripsDir` → `AUDIOIN_RIPS_DIR` from `/etc/audioos/audioos.conf` → the same key from
  `/usr/local/lib/audioos/defaults.conf` → `/var/lib/squeezeboxserver/AudioIn-Rips`. Proposal for Audio$OS:
  `AUDIOIN_RIPS_DIR=/data/AudioIn-Rips` (a Samba share like `CD-Rips`). Inside: the hidden `.sessions` (side recordings:
  `.flac`, `.peaks`, `.json`, cover) and the exported albums. A 25 min side at 24/96 is about 550 MB of FLAC.
- **The timeshift buffer is in the RAM of the helper process**: `ringMinutes` (10 by default) × ~35 MB per minute at 24/96
  (~17 MB/min at 48 kHz). 10 min = ~350 MB of RAM while the input is open. The input closes after `idleClose` (10 min) without
  listening/recording, and the memory is then freed (the helper process stays, small).

## 6. Process priorities

| Process | Priority | Why |
|---|---|---|
| `audioin-capture` (Perl) and `arecord` | nice 0, default ionice | must not lose samples; ALSA buffer 2 s |
| `flac` encoder of the recording | nice 10 | may lag (it reads from the buffer) |
| cutting/export, `cp` when moving | `nice -n 10 ionice -c3` | background jobs |
| `audioin-tap` + `flac` for listening | as LMS starts them | the same as any transcoding |

Nothing is RT and nothing goes into `audio.slice`. If Audio$OS isolates cores for the DAC/squeezelite, `arecord` should stay
on the non-isolated cores (it inherits the LMS cgroup). Lost samples are reported as `xrun` (log, page, a mark in the
recording).

## 7. The same card as input and DAC

Cards with one clock (MOTU M2, Scarlett, Omega…) run at one sample rate for input and output. While the input is open,
a local squeezelite on the same card cannot open another sample rate (the player gets an error, the recording is not interrupted).
The input is open only while listening/recording/watching the meter. Proposal for Audio$OS: a recording card separate from the DAC
(for example SMSL for playback, Omega/Scarlett for recording), as it is now.

## 8. Material Skin

At startup the plugin adds its block to `<prefs>/material-skin/custom.js` (between `// AudioIn start` and `// AudioIn end`),
like AudioCD and Unified Music; other blocks are not touched. Removal: `packaging/uninstall.sh`.

## 9. Check (smoke test)

```sh
cat /proc/asound/cards; arecord -l                 # the card is visible
id squeezeboxserver | grep -q audio && echo ok      # group
ls -l /var/lib/squeezeboxserver/Plugins/AudioIn/Bin/audioin-tap   # -rwxr-xr-x
curl -s -X POST -d '{"id":1,"method":"slim.request","params":["",["audioin","status"]]}' http://localhost:9000/jsonrpc.js
```

Then on the page (Extras → Audio In): Open input → the meter moves when the source plays → Listen on a player → Pause 1 min,
then Play (continues where it stopped) → Record 1 min, Marker, Stop → Edit tracks → Export album.

## 10. Check status (2026-11-20)

- All functions were checked on the development server (Ubuntu 24.04, LMS 9.1.1) with a file as the source and with the built-in HDA
  card (`arecord`, S32_LE, 24/96, no xruns).
- Lexicon Omega on Audio$OS: recognized, `arecord` 24/48 with both inputs works (noise ~ -101 dBFS). Recording a real
  source is waiting for cables.
- Not checked: long listening (clock drift, several hours), a card with more than 2 channels, 192 kHz.
- Known: LMS stops a stream of unknown duration after a pause, so `audioin://live` has a duration of 24 h (apps
  show 24:00:00).
