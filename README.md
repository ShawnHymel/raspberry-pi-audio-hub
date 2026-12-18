# Multi-room audio on Raspberry Pi

A hub that captures analog audio — a record player, or anything line-level —
and distributes it in sync to one or more networked speaker endpoints, using
[Snapcast](https://github.com/badaix/snapcast).

```
                 ┌──────────────────────────────────┐
  Record player  │  HUB  (siren)                    │
    → preamp ────┤  Pi 4 + HiFiBerry DAC2 ADC Pro   │
  Aux 1/8" ──────┤                                  │
                 │  snapserver                      │
                 └────────────────┬─────────────────┘
                                  │  network
                 ┌────────────────┴─────────────────┐
                 │  CLIENT  (sandy)                 │
                 │  Pi 3B+ + HiFiBerry Digi+ I/O    │
                 │  snapclient → TOSLINK → Denon AVR│
                 └──────────────────────────────────┘
```

Everything runs at **44100:16:2** end to end. Nothing resamples, nothing
converts bit depth, and clients never reopen the audio device when the source
changes.

---

## Contents

| Path | What it covers |
|---|---|
| [`hub/README.md`](hub/README.md) | Building the hub: OS, HiFiBerry ADC, gain staging, snapserver |
| [`hub/setup-hub.sh`](hub/setup-hub.sh) | Idempotent setup script for the hub |
| [`hub/check-levels.sh`](hub/check-levels.sh) | Record a sample and report capture levels |
| [`clients/sandy/README.md`](clients/sandy/README.md) | Speaker endpoint: Pi 3B+, Digi+ I/O, snapclient |
| [`clients/sandy/fan-control.md`](clients/sandy/fan-control.md) | Cabinet cooling and status LED |
| [`clients/sandy/fan_ctl.py`](clients/sandy/fan_ctl.py) | The fan controller |
| [`clients/sandy/fan-ctl.service`](clients/sandy/fan-ctl.service) | systemd unit for it |
| [`docs/wifi-tuning.md`](docs/wifi-tuning.md) | Optional: making Snapcast reliable on a multi-AP Wi-Fi network |

Hosts are named after Final Fantasy summons. The hub is `siren`; clients are
the Magus Sisters (`sandy`, with `cindy` and `mindy` to follow).

---

## Status

- [x] Analog capture with gain staging
- [x] Snapserver distributing to networked clients
- [x] One speaker endpoint (optical into an AVR)
- [x] Cabinet fan control and status LED
- [ ] Spotify Connect source (`librespot`)
- [ ] AirPlay source (`shairport-sync`)
- [ ] Priority-based automatic source switching (`meta://`)
- [ ] Level matching between analog and digital sources
- [ ] Additional zones

---

## Build order

If you are starting from nothing, this order avoids debugging two things at
once:

1. **Hub, as far as a verified capture.** `arecord` to a WAV, check the levels
   with `sox`, listen to it. No networking involved.
2. **Snapserver with the ALSA source only.** Test it using the web UI at
   `:1780`, which is itself a client — no endpoint hardware needed.
3. **One client.** This is where you find out what your network is really
   like.
4. **Everything else.** Extra sources, extra zones, fan control.

---

## Things that cost the most time

Recorded here because none of them are obvious, and each took a while:

**The RCA jacks on the DAC2 ADC Pro are an output.** The analog input is the
3.5 mm jack. Feeding a source into the RCAs produces a recording of correct
length containing nothing but digital silence.

**Wi-Fi roaming is invisible until you look for it.** A stationary Pi left a
working access point roughly forty times a day, and each transition cost
seconds of audio. See [`docs/wifi-tuning.md`](docs/wifi-tuning.md).

**Router-side AP binding alone makes roaming worse, not better.** It refuses
the arrival but cannot prevent the departure, so the client drops a working
link and then can't get back.

**`systemctl start` on a running unit does nothing.** Edit
`/etc/default/snapclient` and you must `restart`, or the client silently keeps
its old configuration.

**Never run a foreground snapclient alongside the service.** Snapcast keys
clients by MAC, so two instances on one machine fight over the same identity.

**Fan current must not flow through the Pi's header.** It causes under-voltage
that presents as the Wi-Fi dropping while the Pi stays up.
