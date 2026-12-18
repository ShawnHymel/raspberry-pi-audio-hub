# Wi-Fi tuning for multi-AP networks

> **Optional.** This document is specific to running the system over Wi-Fi on a
> network with more than one access point. On a single-AP network, or with the
> hub and clients on Ethernet, none of it applies.

Snapcast synchronises playback across clients to within milliseconds. It
tolerates ordinary Wi-Fi jitter without trouble, but it cannot absorb a
**link transition**. Every roam between access points costs seconds of
silence, and a failed roam can cost a minute.

This bit a build running on an ASUS AiMesh pair (main router plus one node,
wireless backhaul). The symptoms were obscure enough to be worth recording.

---

## Symptoms

- Audio cuts out for 30–60 seconds mid-track, then returns on its own
- A machine is pingable from the router but not from another client
- ARP resolves but `ping` and `ssh` both time out
- SSH sessions drop at the same moment the audio does
- Snapclient logs `Time sync request failed: Connection timed out`, then takes
  35 or 69 seconds to reconnect — those durations are TCP SYN retry backoff
  (1+2+4+8+16 = 31 s, +32 = 63 s), meaning packets are being dropped outright

The giveaway is in `dmesg`:

```
wlan0: disconnect from AP aa:bb:cc:dd:ee:01 for new auth to aa:bb:cc:dd:ee:02
wlan0: aa:bb:cc:dd:ee:02 denied authentication (status 33)
wlan0: aa:bb:cc:dd:ee:01 rejected association temporarily; comeback duration 1999 ms
wlan0: association with aa:bb:cc:dd:ee:01 timed out
```

A stationary device with a strong signal left a working AP, was refused by the
other one, and then couldn't get back for half a minute.

---

## Diagnosis

Count roams. On a device that never moves, this should never increase:

```bash
dmesg | grep -c 'for new auth to'
```

Watch the link and the latency to the hub:

```bash
iw dev wlan0 link
ping -i 1 -O 192.168.1.10 | while read l; do echo "$(date '+%H:%M:%S') $l"; done | tee ~/ping.log
```

`-O` logs missing replies explicitly, so gaps are visible rather than inferred.
Note that `ping -D` prints Unix epoch timestamps, which is why the `while read`
wrapper is there.

Healthy figures on 5 GHz between two clients on the same AP: 6–10 ms average,
mdev under about 7, zero loss.

If pings keep flowing while audio stops, the problem is not the network.

---

## The fixes

### 1. Disable Roaming Assist (do this first)

ASUS web UI → **Advanced Settings → Wireless → Professional** → select band →
**Roaming assistant** → Disable. It is a per-band setting, so do 2.4 GHz and
5 GHz separately. On AiMesh it applies network-wide from the main router.

Roaming Assist disconnects clients whose RSSI falls below a threshold, to push
them onto a better AP. The flaw is that the AP only knows your signal relative
to *itself* — it has no idea whether a better option exists. A device sitting
between two APs gets kicked, reconnects to something no better, and the cycle
repeats.

### 2. Pin the BSSID on each machine

```bash
sudo iw dev wlan0 scan | grep -E '^BSS|signal:|SSID:'
sudo nmcli connection modify <profile> 802-11-wireless.bssid AA:BB:CC:DD:EE:01
sudo nmcli connection up <profile>
```

**Put the hub and all clients on the same AP.** Audio then never crosses a
wireless mesh backhaul, which halves the airtime and adds a hop.

### 3. Add a fallback profile

Pinning is the fragile part of this setup: a pinned client cannot fail over,
and consumer APs generate *virtual* BSSIDs (the locally-administered bit is
set — first octet `x2`, `x6`, `xA`, `xE`) that can change when the radios
restart. A firmware update or a settings change can strand a pinned device.

```bash
sudo nmcli connection clone alfa alfa-fallback
sudo nmcli connection modify alfa-fallback 802-11-wireless.bssid ""
sudo nmcli connection modify alfa-fallback connection.autoconnect-priority 1
sudo nmcli connection modify alfa connection.autoconnect-priority 10
```

NetworkManager tries the pinned profile first and falls back to the unpinned
one if that BSSID has vanished.

### 4. Disable power save

Default-on with `brcmfmac` (Pi onboard radios) and the cause of multi-second
stalls on an otherwise healthy link.

```bash
sudo nano /etc/NetworkManager/conf.d/wifi-powersave.conf
```
```ini
[connection]
wifi.powersave = 2
```
```bash
sudo systemctl restart NetworkManager
iw wlan0 get power_save      # expect: off
```

### 5. Avoid DFS channels

Router → **Wireless → General**: disable **DFS channel** selection and
disable **160 MHz** bandwidth.

DFS channels (100–144) require the AP to vacate immediately on radar detection
and perform a 60-second availability check before transmitting again. That is a
minute of total outage at random. A 160 MHz block anchored at channel 36 spans
into the DFS range, so leaving it enabled reinstates the problem even if the
control channel is non-DFS.

Note also that some client drivers (`mt76x2u` among them) handle DFS channels
poorly, and a device may silently fail to join when the AP moves to one. This
presented as "everything reconnected after a router reset except the hub".

### 6. Use 5 GHz

2.4 GHz measured 25.8 ms average with mdev 31.8 and a 122 ms peak. The same
link on 5 GHz measured 9.96 ms average, mdev 6.9. Bandwidth is not the issue —
FLAC at 44100:16:2 is roughly 700 kbps — but latency consistency is.

```bash
sudo nmcli connection modify <profile> wifi.band a
```

---

## The non-obvious part

**Router-side AP binding is not a substitute for client-side BSSID pinning,
and using binding alone is worse than using neither.**

Binding is enforced at the access point. The client has no idea it is bound, so
it still decides to roam, drops a working association, and is refused on
arrival. The refusal works exactly as designed — but the *attempt* is what
costs the outage, and recovery is slow because the original AP often
temporarily rejects the re-association as well.

Use both, or use pinning alone. Binding by itself produces a client that roams
like an unbound one but can never complete the roam.

---

## Verification

After applying the fixes, note the baseline and play a full album:

```bash
dmesg | grep -c 'for new auth to'
```

The count should not move. Latency should stay in single digits. A full side
with no dropouts is the acceptance test.
