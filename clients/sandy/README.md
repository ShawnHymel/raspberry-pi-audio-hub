# Client: `sandy`

Living-room speaker endpoint. A Raspberry Pi 3B+ with a HiFiBerry Digi+ I/O
feeding a Denon AVR over optical S/PDIF, running `snapclient` against the
[hub](../../hub/README.md).

It also runs a [temperature-controlled fan and status LED](fan-control.md) for
the cabinet the AVR lives in — independent of the audio path, documented
separately.

```
hub (siren) ──wifi──► sandy ──TOSLINK──► Denon AVR ──► speakers
                        │
                        └── TMP102 + 2x 140mm fans + LED  (cabinet cooling)
```

---

## Required hardware

| Item | Notes |
|---|---|
| Raspberry Pi 3B+ | Any Pi works. A Zero 2 W would do for audio alone. |
| [HiFiBerry Digi+ I/O](https://www.hifiberry.com/shop/boards/hifiberry-digi-io/) | Digi+ / Digi2 Standard are equivalent here. |
| microSD card, 16 GB+ | |
| 5V 2.5A micro-USB supply | |
| TOSLINK optical cable | To the AVR |

Use the **same OS and architecture as the hub** — Raspberry Pi OS Lite 64-bit —
so package versions line up. One less variable when debugging sync.

---

## Connections

```
Pi 3B+ + Digi+ I/O ──optical──► Denon AVR (optical input, Stereo mode)
```

Nothing else is needed for audio. The Digi+ is a bit-perfect S/PDIF
transmitter with **no hardware volume control** — `amixer` will show no
playback volume at all. Volume is handled by snapclient's software mixer and
by the AVR.

For the fan and sensor wiring, see [fan-control.md](fan-control.md).

---

## Build

### 1. Flash

Raspberry Pi OS Lite (64-bit) via Raspberry Pi Imager. In the customisation
dialog set hostname (`sandy`), username, SSH, Wi-Fi and locale.

> Keep the username consistent across machines. `fan-ctl.service` hardcodes
> an absolute path to a venv under `/home/<user>/`.

```bash
sudo apt update && sudo apt full-upgrade -y
```

### 2. Configure `/boot/firmware/config.txt`

```bash
sudo nano /boot/firmware/config.txt
```

```ini
# Onboard audio must be OFF. snd_bcm2835 drives the analog jack using the
# hardware PWM channels, which the fan controller needs.
#dtparam=audio=on

# Drop HDMI audio so the card numbering stays stable
dtoverlay=vc4-kms-v3d,noaudio

# HiFiBerry Digi+ / Digi+ I/O / Digi 2 Standard
dtoverlay=hifiberry-digi

# For the fan controller (omit if not fitting one)
dtparam=i2c_arm=on
dtoverlay=pwm-2chan,pin=12,func=4,pin2=13,func2=4
```

The `pwm-2chan` **pin remap is mandatory**. The overlay defaults to GPIO 18/19,
which the Digi+ needs for I2S. Loading it unmodified breaks audio.

The HiFiBerry HAT has an EEPROM and will often be detected without the
explicit overlay — adding it anyway is harmless and makes the config
self-documenting.

```bash
sudo reboot
```

### 3. Verify

```bash
aplay -l                              # snd_rpi_hifiberry_digi
ls /sys/class/pwm/pwmchip0            # PWM exposed
cat /sys/class/pwm/pwmchip0/npwm      # 2
```

With onboard audio and HDMI disabled, the HiFiBerry should be the only card.
Address it by name — `hw:CARD=sndrpihifiberry` — never `hw:0`.

### 4. Prove the audio path

```bash
speaker-test -D hw:CARD=sndrpihifiberry -c 2 -t sine -f 440 -l 1
```

Denon on the optical input, in **Stereo** rather than a surround mode — some
surround modes sit waiting for a bitstream that never arrives. The front panel
should show PCM.

Silence with no error from `speaker-test` means the Pi is transmitting fine
and the problem is input assignment or sound mode on the AVR.

### 5. Install snapclient

Debian ships an older release; take the upstream build. Check the current
filename at [github.com/snapcast/snapcast/releases](https://github.com/snapcast/snapcast/releases).

```bash
cd ~
wget https://github.com/snapcast/snapcast/releases/download/v0.35.0/snapclient_0.35.0-1_arm64_trixie.deb
sudo apt install -y ./snapclient_0.35.0-1_arm64_trixie.deb
```

Use `apt install ./file.deb`, not `dpkg -i` — it resolves dependencies.

The install enables and starts the service immediately.

### 6. Configure

```bash
sudo systemctl stop snapclient
sudo nano /etc/default/snapclient
```

```ini
SNAPCLIENT_OPTS="-s hw:CARD=sndrpihifiberry tcp://192.168.1.10:1704"
```

Substitute the hub's address. Note the **`tcp://` scheme is required** in
0.35 — a bare IP is rejected, and `--host` is deprecated in favour of the
server URI as the final argument.

```bash
sudo systemctl restart snapclient
```

**`restart`, not `start`.** Starting an already-running unit does nothing, so
your options are silently ignored and the client falls back to mDNS discovery
and the `default:` ALSA device.

### 7. Verify it took

```bash
ps -o args= -C snapclient
journalctl -u snapclient -n 30 --no-pager -o cat
```

You want the options on the command line, and in the log:

```
(Alsa) PCM name: hw:CARD=sndrpihifiberry,DEV=0
(Player) Direct hardware device without any conversions
```

`default:` instead of `hw:` means the config was not picked up — `default:`
routes through ALSA's plug layer, which can resample.

`sandy` should now appear in the hub's web UI at `http://<hub>:1780` with its
own volume control.

**Audio is done at this point.** The remaining steps are optional.

### 8. Cabinet fan control (optional)

If this client sits in a closed cabinet with the AVR, see
[fan-control.md](fan-control.md) for wiring, the `config.txt` additions, and
the control logic. In brief:

```bash
# Dependencies and virtualenv
sudo apt install -y python3-gpiozero python3-lgpio python3-venv i2c-tools
mkdir -p ~/fan_ctl && cd ~/fan_ctl
python3 -m venv --system-site-packages .venv
source .venv/bin/activate
pip install smbus2 rpi-hardware-pwm

# The controller
cp /path/to/repo/clients/sandy/fan_ctl.py ~/fan_ctl/
python ~/fan_ctl/fan_ctl.py          # test in the foreground first

# The service
sudo cp /path/to/repo/clients/sandy/fan-ctl.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now fan-ctl
journalctl -u fan-ctl -f
```

The `config.txt` entries for I2C and PWM are already in step 2 above, so no
further reboot is needed.

> `fan-ctl.service` hardcodes `/home/sgmustadio/fan_ctl/.venv/bin/python`.
> Edit it if your username or install path differs — systemd does not expand
> `~` and does not source a shell.

---

## Network

If the hub and client are on Ethernet, skip this.

Over Wi-Fi, two things matter and both are covered in
[docs/wifi-tuning.md](../../docs/wifi-tuning.md):

- **Disable power save.** Default-on with `brcmfmac`, and the cause of
  multi-second stalls. Measured here: 25.8 ms average latency with it on,
  9.96 ms with it off and on 5 GHz.
- **Use 5 GHz, and put the client on the same AP as the hub**, so audio never
  crosses a wireless mesh backhaul.

The 3B+ is dual-band (CYW43455) — the plain 3B is 2.4 GHz only.

---

## Troubleshooting

| Symptom | Cause |
|---|---|
| `Device or resource busy`, repeating | `snapclient.service` is running *and* you started a foreground instance |
| Client connects, disconnects, reconnects in a loop | Two clients sharing one MAC — snapcast keys clients by MAC address |
| `Invalid URI - expected format "<scheme>://<host>"` | Add `tcp://` |
| Log shows `default:` not `hw:` | Config not loaded — use `systemctl restart` |
| Takes 35 or 69 seconds to connect | TCP SYN retry backoff; packets being dropped. See the Wi-Fi doc. |
| Audio drops for 30–60 s mid-track | Wi-Fi roaming. See the Wi-Fi doc. |
| `No chunk received for 5000ms. Closing ALSA` | Normal — the source stream is idle |
| No audio, no error from `speaker-test` | AVR input assignment or sound mode |

Useful one-liners:

```bash
dmesg | grep -c 'for new auth to'      # roam count; should not increase
journalctl -u snapclient -f
systemctl is-active snapclient
```

---

## Notes

**Never run a foreground `snapclient` while the service is active.** Both
identify by the same MAC, the server disconnects one as the other arrives, and
you get a reconnect loop plus an ALSA conflict. Stop the service first.

**Enable persistent logging.** Intermittent faults are only diagnosable from
logs that survive a reboot, and the journal is volatile by default:

```bash
sudo mkdir -p /var/log/journal
sudo systemd-tmpfiles --create --prefix /var/log/journal
sudo sed -i 's/^#\?SystemMaxUse=.*/SystemMaxUse=100M/' /etc/systemd/journald.conf
sudo systemctl restart systemd-journald
```

**Keep Raspotify installed but disabled** if you want a fallback while
reworking the Snapcast setup — `systemctl start raspotify` gets music back in
one command.
