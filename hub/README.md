# Audio Hub (`siren`)

This is the **hub** of a multi-room audio system built on Raspberry Pi. The hub
captures analog audio (record player, or any line-level source) and will
eventually distribute it, along with Spotify and AirPlay, to one or more
networked speaker clients.

This document covers building the hub from a blank SD card through to a
verified, correctly gain-staged analog capture.

```
                         ┌─────────────────────────────┐
  Record player ──┐      │  HUB (siren)                │
  (via preamp)    ├─ switch ─► HiFiBerry DAC2 ADC Pro  │
  Aux 1/8" in ────┘      │         │                   │
                         │    Raspberry Pi 4           │
                         │         │                   │
                         └─────────┼───────────────────┘
                                   │ Wi-Fi / Ethernet
                                   ▼
                         Speaker clients (see client README)
```

**Status:** analog capture and Snapcast distribution working. Spotify and
AirPlay sources not yet added.

See also: [clients/sandy](../clients/sandy/README.md) for a speaker endpoint,
and [docs/wifi-tuning.md](../docs/wifi-tuning.md) if running over Wi-Fi.

---

## Required hardware

| Item | Notes |
|---|---|
| Raspberry Pi 4 (2 GB+) | Pi 5 also fine. Pi 3B+ works but has no USB 3 and weaker I/O. |
| [HiFiBerry DAC2 ADC Pro](https://www.hifiberry.com/shop/boards/dac2adcpro/) | DAC+ ADC Pro is equivalent for this purpose. |
| microSD card, 16 GB+ | A good-quality card. Cheap cards fail read-only. |
| 5V 3A USB-C power supply | The official Pi supply is a safe choice. |
| Phono preamp | Only if your turntable has no built-in preamp. |
| **RCA-to-3.5mm stereo cable** | Preamp line out → HiFiBerry input. See warning below. |
| USB Wi-Fi adapter (optional) | Alfa AWUS036ACM (mt7612u) — in-kernel driver, external antenna. Skip if using Ethernet. |

**Ethernet is strongly preferred for the hub.** Every client's audio passes
through this machine. If a cable run is possible, take it — it removes an
entire class of problems documented in the Wi-Fi section below.

---

## Connections

### ⚠ The RCA jacks are an OUTPUT

The most common mistake with this board. On the DAC2 ADC Pro:

| Connector | Direction | Use |
|---|---|---|
| **J2 — 3.5mm jack** | **INPUT** | ← preamp / line-level source |
| White + red RCA | OUTPUT | DAC output (unused in this build) |
| J4 — 6-pin PCB header | INPUT | Balanced input alternative to J2 |

Plugging a source into the RCA jacks produces **digital silence** — the capture
runs, the file is the right length, and every sample is zero.

### Audio

```
Turntable ──► Phono preamp ──► [switch] ──► RCA-to-3.5mm ──► J2 on HiFiBerry
Aux source ─────────────────────┘
```

### Jumpers

| Jumper | Setting | Why |
|---|---|---|
| Microphone bias (pair flanking J2, marked **4** in the datasheet diagram) | **OPEN** | Both must be closed only for electret microphones. A line-level source needs no bias voltage. |

The board ships with these open. Leave them that way.

### Board specifications worth knowing

- Maximum input: 2.1 Vrms unbalanced (4.2 Vrms balanced)
- Input gain range: −12 dB to +32 dB
- Sample rates: 44.1–192 kHz
- ADC: Burr-Brown PCM1863 · DAC: PCM5122

---

## Step-by-step build

### 1. Flash the OS

Use Raspberry Pi Imager:

- **Raspberry Pi OS Lite (64-bit)** — under *Raspberry Pi OS (other)*
- In the customisation dialog, set: hostname (`siren`), username, password,
  SSH enabled, Wi-Fi credentials, locale/timezone

> **Check you picked the right image.** Before ejecting the card, look at the
> root of the boot partition. You should see `config.txt`, `cmdline.txt`,
> `kernel8.img`, `start4.elf` and an `overlays/` folder. Anything else means
> you flashed a different OS.

> **Full-size SD adapters have a lock switch** on the left edge that is easily
> nudged closed while inserting the card. If the card reads as write-protected,
> check this before anything else.

Verify after first boot:

```bash
cat /etc/rpi-issue        # exists only on Raspberry Pi OS
uname -a
```

### 2. Update

```bash
sudo apt update && sudo apt full-upgrade -y
sudo reboot
```

### 3. Configure the HiFiBerry overlay

Edit `/boot/firmware/config.txt`:

```bash
sudo nano /boot/firmware/config.txt
```

Make these changes:

```ini
# Comment out the onboard audio
#dtparam=audio=on

# Disable HDMI audio (note: ",noaudio" for kms, ",audio=off" for the older fkms)
dtoverlay=vc4-kms-v3d,noaudio

# Enable the HiFiBerry DAC2 ADC Pro
dtoverlay=hifiberry-dacplusadcpro
```

Overlay reference for other HiFiBerry boards:

| Board | Overlay |
|---|---|
| DAC+ ADC Pro, DAC2 ADC Pro | `hifiberry-dacplusadcpro` |
| DAC+ ADC | `hifiberry-dacplusadc` |
| Digi+, Digi 2 Standard | `hifiberry-digi` |
| Digi+ Pro, Digi2 Pro | `hifiberry-digi-pro` |

```bash
sudo reboot
```

### 4. Verify the card is detected

```bash
aplay -l     # playback (DAC side)
arecord -l   # capture (ADC side)
```

Expected:

```
card 3: sndrpihifiberry [snd_rpi_hifiberry_dacplusadcpro], device 0: ...
```

The card **number varies between boots** because HDMI audio devices also
register. Always address the card by name — `hw:CARD=sndrpihifiberry` — never
`hw:0`.

If the card does not appear, add `force_eeprom_read=0` to `config.txt`; the
onboard EEPROM can fail to load and shadow your overlay. Failing that, add
`dtdebug=1` and check `dmesg`.

Check what formats it accepts:

```bash
arecord -D hw:CARD=sndrpihifiberry --dump-hw-params -d 1 /dev/null
```

This board supports `S16_LE` and `S32_LE` only (no `S24_LE`), at 8–192 kHz.
The error at the end of that output is expected — it comes from `/dev/null`
being interpreted as 8-bit mono, not from a fault.

### 5. Install packages and configure the mixer

Run the setup script:

```bash
chmod +x setup-hub.sh check-levels.sh
./setup-hub.sh
```

It is idempotent — safe to re-run. If it changes `config.txt` it will tell you
to reboot and re-run, because the mixer controls don't exist until the overlay
has loaded.

Or do it manually:

```bash
sudo apt install -y alsa-utils sox

# Mic bias off — required for line-level sources
amixer -c sndrpihifiberry sset 'ADC Mic Bias' 'Mic Bias off'

# Input selection: on-board unbalanced (3.5mm jack).
# These are the defaults, but set them explicitly to be sure.
amixer -c sndrpihifiberry sset 'ADC Left Input'  'VINL1[SE]'
amixer -c sndrpihifiberry sset 'ADC Right Input' 'VINR1[SE]'

# Starting gain — tuned in the next step
amixer -c sndrpihifiberry sset 'PGA Gain Left'  '0.0dB'
amixer -c sndrpihifiberry sset 'PGA Gain Right' '0.0dB'
```

For a **balanced** source on J4, use `{VIN1P, VIN1M}[DIFF]` (left) and
`{VIN2P, VIN2M}[DIFF]` (right) instead.

### 6. Gain staging

This is the step that determines capture quality. Clipping at the ADC is
unrecoverable — no downstream setting fixes a squared-off waveform.

Play a **loud** passage on your source, then:

```bash
./check-levels.sh
```

This records 30 seconds with a live VU meter, then reports peak and RMS for
both channels in amplitude and dBFS, flags clipping or silence, and checks
channel balance.

The equivalent by hand:

```bash
arecord -D hw:CARD=sndrpihifiberry -f S16_LE -r 44100 -c 2 -V stereo -d 30 ~/test.wav
sox ~/test.wav -n stat
```

**Target: maximum amplitude 0.55–0.70.** Never 1.000.

Adjust in 0.5 dB steps (range −12 to +40 dB, same value both channels):

```bash
amixer -c sndrpihifiberry sset 'PGA Gain Left'  '3.0dB'
amixer -c sndrpihifiberry sset 'PGA Gain Right' '3.0dB'
```

Re-record after every change — the PGA is analog gain ahead of the converter,
so it only affects new captures.

Why not aim for 0.85? Vinyl clicks and pops are transients well above the
music's peak, and a hotter pressing can be several dB louder than your test
record. Headroom costs almost nothing here; the noise floor of vinyl and the
phono preamp sits far above the 16-bit floor.

*Reference: with a Pro-Ject preamp and `3.0dB` on both channels, Stayin' Alive
peaked at 0.564 with RMS 0.070.*

**Check both channels:**

```bash
sox ~/test.wav -n remix 1 stat 2>&1 | grep -E "Maximum amplitude|RMS     amplitude"
sox ~/test.wav -n remix 2 stat 2>&1 | grep -E "Maximum amplitude|RMS     amplitude"
```

A 1–2 dB difference is normal — cartridge channel balance is typically specced
at 1–2 dB, and program material isn't symmetric. Don't trim the PGA to
compensate unless you've measured with a known-balanced source.

**Persist the mixer settings** (they reset on reboot otherwise):

```bash
sudo alsactl store
```

### 7. Listen

Numbers confirm the levels; only your ears catch hum, a channel swap, or a
cartridge tracking problem.

```powershell
# From a Windows PC
scp sgmustadio@siren.local:~/test.wav .
```

```bash
# Or play locally through the DAC side of the board
aplay -D hw:CARD=sndrpihifiberry ~/test.wav
```

---

## Network setup

Skip this section if the hub is on Ethernet.

### USB Wi-Fi adapter (Alfa AWUS036ACM)

The mt7612u chipset has an in-kernel driver — plug it in and it works. Confirm:

```bash
dmesg | tail -20     # expect mt76x2u firmware load
nmcli device         # expect a new wlanN
```

### Create a profile bound to the adapter's MAC

**Bind by MAC, not interface name.** Interface names change: with the onboard
radio enabled the adapter is `wlan1`, and it becomes `wlan0` once the onboard
radio is disabled. A profile pinned to `wlan1` silently stops matching and the
Pi comes up with no network.

```bash
# Replace SSID, password, and MAC
sudo nmcli connection add type wifi ifname '*' con-name alfa \
  ssid "YourSSID-5G" \
  wifi-sec.key-mgmt wpa-psk wifi-sec.psk "yourpassword"

sudo nmcli connection modify alfa 802-11-wireless.mac-address 00:C0:CA:XX:XX:XX
sudo nmcli connection modify alfa 802-11-wireless.band a      # pin to 5 GHz
sudo nmcli connection modify alfa connection.autoconnect-priority 10
sudo nmcli connection up alfa
```

Use `sae` instead of `wpa-psk` for WPA3-only networks.

Verify:

```bash
iw dev wlan1 link                  # want a 5 GHz frequency
ping -c 20 -I wlan1 192.168.1.1    # want low, consistent latency
```

### Disable the onboard radio

Only after the adapter is confirmed working, and **with Ethernet plugged in as
a fallback**:

```bash
echo "dtoverlay=disable-wifi" | sudo tee -a /boot/firmware/config.txt
sudo reboot
```

Also delete any leftover profile for the onboard radio, or it will claim
`wlan0` when the adapter inherits that name:

```bash
sudo nmcli connection delete netplan-wlan0-YourSSID
```

> Deleting the active connection drops your SSH session. Chain the commands
> with `&&` so the replacement comes up in the same breath.

### Multi-AP networks

> **Optional, and specific to this setup.** If you have more than one access
> point, a stationary device will roam between them, and every transition is
> an audio dropout. Symptoms, diagnosis and fixes — BSSID pinning, Roaming
> Assist, DFS channels, power save — are in
> [docs/wifi-tuning.md](../docs/wifi-tuning.md).
>
> The short version: **disable Roaming Assist on the router, pin the BSSID on
> the client, and put the hub and all clients on the same AP.** Router-side AP
> binding alone is not enough — it refuses the arrival but cannot prevent the
> departure.

### Enable persistent logging

Intermittent faults are only diagnosable from logs that survive a reboot.

```bash
sudo mkdir -p /var/log/journal
sudo systemd-tmpfiles --create --prefix /var/log/journal
```

Cap it in `/etc/systemd/journald.conf`:

```ini
SystemMaxUse=100M
SystemMaxFileSize=10M
```

```bash
sudo systemctl restart systemd-journald
```

---

## Snapcast server

Snapserver reads the ALSA capture device, encodes it, and distributes it to
synchronised clients.

### Install

Debian ships an older release; take the upstream build. Check the current
filename at [github.com/snapcast/snapcast/releases](https://github.com/snapcast/snapcast/releases)
— the pattern is `snapserver_<version>-1_arm64_trixie.deb`.

```bash
cd ~
wget https://github.com/snapcast/snapcast/releases/download/v0.35.0/snapserver_0.35.0-1_arm64_trixie.deb
sudo apt install -y ./snapserver_0.35.0-1_arm64_trixie.deb
```

Use `apt install ./file.deb`, not `dpkg -i` — it resolves dependencies,
including `avahi-daemon` for client discovery.

### Configure

```bash
sudo cp /etc/snapserver.conf /etc/snapserver.conf.orig
sudo nano /etc/snapserver.conf
```

The shipped file is heavily commented and worth keeping as reference. In the
`[stream]` section:

```ini
[stream]
source = alsa:///?name=Turntable&sampleformat=44100:16:2&device=hw:CARD=sndrpihifiberry&idle_threshold=10000&silence_threshold_percent=0.1

sampleformat = 44100:16:2
codec = flac
buffer = 1000
```

| Setting | Why |
|---|---|
| `device=hw:CARD=...` | By name, not `hw:0` — card numbers shuffle across reboots |
| `idle_threshold=10000` | Seconds of silence before the stream is marked idle. Long enough to ride through a gap between tracks, short enough to hand over to another source promptly. |
| `silence_threshold_percent` | What counts as silence. Raise it if a noisy preamp keeps the stream awake with a dead turntable. |
| `codec=flac` | Lossless, ~26 ms latency, roughly half the bandwidth of `pcm`. Use `pcm` only if you need zero added latency. |
| `buffer=1000` | Milliseconds of sync buffer. The default is generous; reduce it only if latency matters in-room. |

```bash
sudo systemctl restart snapserver
systemctl status snapserver
```

Web UI on `http://<host>:1780`.

### Verify

With a record playing, the server log should show one clean state change and
stay there:

```bash
journalctl -u snapserver -f
```

```
(PcmStream) State changed: Turntable, state: idle => playing
```

Repeated flapping between `playing` and `idle` means the silence threshold is
cutting in during quiet passages — raise `silence_threshold_percent`.

### Testing without a client

The Snapcast web UI is itself a full client, so you can hear the stream from
a browser before any endpoint exists. Open `http://<host>:1780` on another
machine, unmute, and play a record. Better than a local loopback test —
capture and playback on the same sound card contend for one clock domain and
produce XRUNs that tell you nothing about the real setup.

If you do want a local loopback anyway, install `snapclient` on the hub and
point it at `tcp://127.0.0.1:1704` with the DAC side as the output — but
**disable the service afterwards**, or it will keep reconnecting and confuse
the client list:

```bash
sudo systemctl disable --now snapclient
```

---

## Design decisions

**Stream format: 44100:16:2.** Every source in the system is native 44.1 kHz —
Spotify decodes to it, AirPlay is fixed at 44100:16:2, and the ADC and the
client's S/PDIF output both handle it natively. Nothing resamples and nothing
converts bit depth, so clients never have to reopen the audio device when the
source changes.

**Why not 24- or 32-bit capture?** The PCM1863's dynamic range is ~110 dB, so
it delivers fewer than 18 honest bits. Below that sits the phono preamp's noise
floor and vinyl surface noise, both far above the 16-bit floor. There is no
processing stage in this path where rounding could accumulate. Capture deeper
if you're archiving records to files — that's a different job.

---

## Troubleshooting

| Symptom | Cause |
|---|---|
| `test.wav` is pure digital silence | Source plugged into the RCA jacks (output) instead of J2 |
| Card missing from `arecord -l` | Wrong overlay, or EEPROM shadowing it — try `force_eeprom_read=0` |
| `Sample format non available` | Board accepts `S16_LE`/`S32_LE` only |
| Mixer settings lost after reboot | `sudo alsactl store` |
| Pi reachable by ARP but not ping/SSH | Wi-Fi roaming between APs, or client isolation |
| Pi vanishes after `disable-wifi` | Profile pinned to an interface name instead of a MAC |
| Pi won't rejoin after a router change | BSSID pin now stale, or the AP moved to a DFS channel |
| `vcgencmd get_throttled` ≠ `0x0` | Under-voltage — check supply and cabling |
| Stream flaps `playing` ⇄ `idle` | `silence_threshold_percent` too low for the preamp's noise floor |
| XRUNs on a loopback test | Capture and playback contending on one sound card — use a separate client |

---

## Next steps

- [x] Snapserver with ALSA source
- [x] Snapclient on speaker device — see [clients/sandy](../clients/sandy/README.md)
- [ ] librespot source (Spotify Connect)
- [ ] shairport-sync source (AirPlay)
- [ ] `meta://` source for priority-based auto-switching
- [ ] Level matching between sources (vinyl captures ~5 dB below digital
      sources by design, because of ADC headroom)

---

## References

- [HiFiBerry Linux configuration](https://www.hifiberry.com/docs/software/configuring-linux-3-18-x/)
- [HiFiBerry DAC2 ADC Pro datasheet](https://www.hifiberry.com/docs/data-sheets/datasheet-dac2-adc-pro/)
- [Snapcast configuration](https://github.com/badaix/snapcast/blob/master/doc/configuration.md)
- [morrownr/USB-WiFi](https://github.com/morrownr/USB-WiFi) — Linux USB Wi-Fi adapter guidance
