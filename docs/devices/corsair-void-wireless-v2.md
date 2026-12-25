# Local audio device: CORSAIR VOID WIRELESS v2 headset

Primary local microphone/headphone for early media-hub development (connected
2026-12-24). Product pages: [VOID WIRELESS v2 manual / quick start](https://www.corsair.com/us/en/explorer/gamer/headsets/void-wireless-v2/)
(Corsair ships no paper info card; the web quick-start is the manual).

## How it presents on this machine

Two separate USB devices (same serial `A9RLC62606OI76`):

| USB ID | Name | What it is | Linux interface |
| --- | --- | --- | --- |
| `1b1c:2a08` | CORSAIR VOID WIRELESS v2 Gaming Receiver | 2.4 GHz USB dongle ("wireless USB transmitter") | ALSA card 5 `Gaming` (USB audio playback + capture) plus HID `hidraw9` (consumer control) and `hidraw10` (vendor control, interface 4) |
| `1b1c:2a09` | CORSAIR VOID WIRELESS v2 Gaming Headset | USB charging cable connected to the headset | HID only (`hidraw7`, `hidraw8`) — **no audio interface**; charging/control only |

- Audio only flows over the dongle's 2.4 GHz RF link. The charging cable does
  not provide a USB audio device.
- Card 5 `Gaming`: playback 2ch S16_LE/S24_3LE @ 48/96 kHz; capture mono S16_LE
  @ 16/48 kHz.
- PipeWire (1.6.12) defaults (as of 2026-12-24):
  - sink: `alsa_output.usb-Corsair_CORSAIR_VOID_WIRELESS_v2_Gaming_Receiver_A9RLC62606OI76-00.analog-stereo`
  - source: `alsa_input.usb-Corsair_CORSAIR_VOID_WIRELESS_v2_Gaming_Receiver_A9RLC62606OI76-00.mono-fallback`
- ALSA mixer: `PCM` (playback) and `Headset` (capture, 100%).
- Dongle LED: solid white = connected to the headset; rapid flashing = pairing
  mode (Corsair tech-tips video / support docs). "Not blinking" alone is
  ambiguous — note the color and whether it is steady or dark.

## Controls and status LED (from Corsair's quick-start guide)

- **Power button, quick press:** toggle between RF wireless (dongle) and
  Bluetooth modes. The headset powers on in RF mode on first use, then resumes
  the last mode it was in when switched off.
- **Power button, press and hold ~3 s:** power on/off.
- **Multifunction button (MFB, below power), hold:** enter Bluetooth pairing
  until the status LED rapid-blinks **red and blue**; when paired the status
  LED **blinks blue** (Bluetooth mode).
- **RF wireless mode:** the status LED blinks
  **red = battery 0–30 %**, **orange = 31–50 %**, **green = 51–100 %**.
- **Charging LED on headset:** same colour bands by battery level (red
  0–30 %, orange 31–50 %, green 51–100 %); per Corsair's tech-tip video, a
  solid green LED means fully charged, flashing red means it needs charging.
  Must be fully charged before first use; a 15-minute quick charge gives up to
  6 h of use (up to 70 h on 2.4 GHz, 130 h on Bluetooth).
- **Microphone boom:** raise = mute, lower = unmute; the headset plays a tone
  on mute/unmute. A raised boom makes the mic capture digital silence.
- **Volume/EQ wheel:** volume; hold ~1 s cycles four EQ presets.
- Official RF pairing (Slipstream) is documented for Windows/macOS **iCUE**
  with the headset plugged in via USB: select the dongle in iCUE, Connections,
  Pair next to USB Wireless Receiver Pairing. No Linux pairing path is
  documented by Corsair. The dongle and headset normally ship paired.
- iCUE (Windows/macOS only) is also how Corsair says to do firmware updates,
  EQ, and sidetone setup. Features unavailable without iCUE: custom EQ,
  sidetone level, firmware update.

## Operating notes observed on this machine (2026-12-24)

- **Unplug the USB charging cable to use the headset.** With the charging cable
  connected (headset enumerated as `1b1c:2a09`) and the headset in RF mode
  (slow-blinking green), the dongle LED stayed dark, `headsetcontrol -b`
  reported `Device is offline or not responding`, and the default source
  captured digital silence. After unplugging the charging cable and leaving the
  headset in RF mode (slow green blink), the dongle LED turned white and the RF
  link came up.
- With the link up: `headsetcontrol -b` reported `BATTERY_AVAILABLE`, 61 %;
  `--microphone-mute-status` reported `unmuted`; a tone played to the default
  sink was audible on the headset (ALSA `PCM` was at 51/74 = -23 dB, so it had
  to be raised to 74/74 for the test; restored to 51 afterwards). A 10 s
  capture of speech on the default source measured -27 dBFS RMS, -3.1 dBFS
  peak, 0.5 s windows roughly -21 to -54 dBFS — mic path works end to end.
  (When idle/muted the receiver delivers digital silence or ~-88 dBFS floor.)
- Quick-press power toggles RF/Bluetooth; the headset resumes the last mode on
  power-up. Dongle LED: dark = no link, white = linked to the headset.
- Idle nodes show as `suspended` in PipeWire and wake when streamed to.

## Linux tooling: HeadsetControl

- `programs/headsetcontrol/headsetcontrol` — HeadsetControl 4.4.0
  (x86_64 release binary), supports `1b1c:2a08` (VOID WIRELESS v2 receiver):
  battery, sidetone, inactive time, microphone mute status
  (reads through the dongle over RF; uses HID interface 4 / `hidraw10`).
- Non-root access: `/etc/udev/rules.d/70-headsetcontrol.rules` (generated with
  `headsetcontrol -u`, `TAG+="uaccess"` for `1b1c:2a08` etc.) lets user
  `stella` open the receiver's hidraw node.
- Usage:
  - `programs/headsetcontrol/headsetcontrol -b` — battery (JSON: `-o json`)
  - `programs/headsetcontrol/headsetcontrol --microphone-mute-status`
  - `programs/headsetcontrol/headsetcontrol -s <0-128>` — set sidetone
  - `programs/headsetcontrol/headsetcontrol -i <0-90>` — auto power-off minutes
- `Device is offline or not responding` / `BATTERY_UNAVAILABLE` means the
  dongle got no reply to its heartbeat to the headset: the headset is not
  linked to the dongle over RF at that moment (off, in Bluetooth mode, or not
  paired), not that the battery is 0 %.

## Sources

- https://www.corsair.com/us/en/explorer/gamer/headsets/void-wireless-v2/ (quick start manual)
- https://www.corsair.com/us/en/explorer/gamer/headsets/void-wireless-v2-battery-life-quick-charging/
- https://www.corsair.com/us/en/explorer/gamer/headsets/how-to-connect-a-void-wireless-v2-headset-to-pc-ps5-more/
- https://help.corsair.com/hc/en-us/articles/6268290956173-How-to-Pair-a-Slipstream-wireless-headset-with-its-wireless-receiver
- HeadsetControl 4.4.0 source: `lib/devices/corsair_void_v2w.hpp`

## media-hub M1 live check (2026-12-25)

Tested `media-hub serve` with `[audio] backend = "pipewire"` (PipeWire
1.6.12, default sink/source auto-selected to the VOID nodes listed above):

- `audio status` / `audio devices`: capture stream attached to
  `alsa_input.…Corsair…VOID…mono-fallback`, playback stream attached to
  `alsa_output.…Corsair…VOID…analog-stereo`; virtual content sink
  `media_hub.content` exported as an `Audio/Sink`.
- 2 s 440 Hz tone via `audio play … --stream sfx.chime`: finished in 2.02 s;
  a `media-hub-playback` sink-input was attached to the VOID sink (id 192)
  during playback.
- 10 s capture via `audio record --source local.default`: 480,000 frames /
  48 kHz mono WAV in 10.05 s; `audio monitor` saw 121 quanta / 58,080 frames
  live (~real-time). **Signal was digital silence (-120 dBFS)** during this
  check: only the dongle `1b1c:2a08` was enumerated (headset USB charging
  device `1b1c:2a09` absent), `headsetcontrol --microphone-mute-status`
  reported "Device is offline or not responding". PipeWire source volume was
  100% and unmuted; ALSA `Headset` capture was 100% [on]. The RF link was
  therefore offline (headset powered off or not connected); capture frames
  themselves flowed end-to-end through the VOID source node.
- Duck demo via the content sink (`pw-play --target=media_hub.content …`
  plus a 2 s `tts.response` clip): `audio content status` showed
  `duck_db = -12.0` during the response, -4.5 mid-release, 0.0 after; the
  `bus:content` tap recording measured -15.07 dBFS RMS pre-duck, -27.06 dBFS
  RMS ducked (-11.99 dB delta), -15.05 dBFS post.
- To complete the audible/mic part of the check: unplug the headset USB
  charging cable, hold the power button ~3 s (RF mode), wait for the dongle
  LED to turn solid white, then repeat `audio record --source local.default
  --seconds 10 --out take.wav` (expect peaks well above -60 dBFS while
  speaking) and `audio play …` (tone audible in the headset).

### Follow-up with headset powered on (2026-12-25)

Headset powered on (RF link up: `headsetcontrol -b` battery 52%, mic
unmuted; dongle `1b1c:2a08` only, no charging-cable USB device). Re-ran the
media-hub M1 live check (`.tmp/m1-online`):

- 10 s `audio record --source local.default`: 480,000 frames / 48 kHz mono,
  peak -64.73 dBFS, RMS -81.89 dBFS (quiet room floor, per-second RMS
  -79.7..-89.4 dBFS; no longer digital silence). `tap:mic.tap` snapshot
  480,000 frames peak -63.86 dBFS / RMS -81.78 dBFS.
- `audio monitor start` → 2 s → `stop`: 96,000 frames, 200 quanta, RMS -81.35
  dBFS, peak -68.03 dBFS (active_quanta 0 below the -45 dBFS speech gate —
  ambient noise only).
- 2 s 440 Hz tone on `sfx.chime`: finished in 2.02 s; VOID sink `RUNNING`
  with a `media-hub-playback` sink-input on sink 192 during playback.
- Content-sink duck re-check: `content.status` duck_db 0.0 → -12.0 during a
  2 s response → 0.0 after release; content-bus tap steady windows -15.1 →
  -27.1 dBFS (~-12 dB).
- Shutdown removed socket and `media_hub.content` sink cleanly.

Speech-level verification (peaks ~-27 dBFS RMS per the earlier 2026-12-24
capture) just needs a record/monitor pass while speaking.

Follow-up listening test: the first duck demo had static/chopping caused by
content-sink prebuffer gaps (fixed: 80 ms prebuffer; tap analysis then showed
max 1-sample zero runs and sine-slope-only sample deltas); with the fix the
user reported the playback "sounded clean".

### Voice loopback check (2026-12-25)

`media-hub serve` (backend pipewire) + `audio record --source local.default
--seconds 16 --out scratch/audio/m1/loopback-read.wav` while reading a
passage aloud, then `audio play loopback-read.wav --stream tts.response
--class response` back through the headset:

- 16.0 s capture, 768,000 frames / 48 kHz mono; speech span 4.5–16.0 s
  (11.5 s of reading), peak -7.12 dBFS, speech RMS -23..-34 dBFS per second
  (max 100 ms RMS -18.0 dBFS), quiet-room floor ~-85 dBFS.
- Loopback played back 16.0 s on `stream:tts.response` (`finished`),
  `counters.playback_underruns = 0`; headset on battery 52%, mic unmuted.
- User listening check: "Seems fine." Daemon shutdown cleaned socket and
  `media_hub.content` node.
