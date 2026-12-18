# Cabinet fan control

The Denon lives in a closed cabinet with a low shelf above it. This runs two
140 mm fans across the top of the AVR when it warms up, and reports state on
an LED visible from outside.

Independent of the audio path — it shares the Pi, nothing else.

| LED | Fans | Meaning |
|---|---|---|
| off | off | Cabinet cool |
| dim, steady | 50% | Warm. In practice, "the Denon is switched on." |
| 1 Hz blink | 100% | Hot. Consider opening the cabinet door. |

Thresholds are deliberately conservative — an early-warning indicator rather
than a thermal limit. The AVR draws 0.1 W in standby and 430 W at full tilt,
so a warm cabinet reliably means the amp is powered on rather than sleeping.
That makes the LED a useful "you left it on" signal.

---

## Hardware

| Item | Notes |
|---|---|
| TMP102 breakout | I2C temperature sensor, 3.3 V |
| 2x Noctua NF-A14 5V PWM | 140 mm, 4-pin. Any 4-pin 5 V PWM fan works. |
| 5 V supply for the fans | **Separate from the Pi.** See below. |
| Red LED + 330 Ω resistor | |
| 4-pin fan Y-splitter | Optional; saves splicing two fans onto one line |

### Why the fans need their own supply

Two NF-A14s draw roughly 0.5 A each. Add a Pi 3B+ under load and you are at
the edge of a 2.5 A supply — and 4-pin fans spin up at **full speed** on
power-up before any PWM signal takes effect, so the surge lands during boot.

Running fan current through the Pi's 5 V header pins causes under-voltage,
which on this build presented as Wi-Fi dropping out while the Pi stayed up.
A separate supply also means a fan fault can never take down the audio.

---

## Connections

### Pi header

| Signal | Pi pin | GPIO | Goes to |
|---|---|---|---|
| 3.3V | 1 | — | TMP102 VCC |
| GND | 9 | — | TMP102 GND |
| SDA | 3 | GPIO 2 | TMP102 SDA |
| SCL | 5 | GPIO 3 | TMP102 SCL |
| LED anode | 11 | GPIO 17 | 330 Ω → LED long leg |
| LED cathode | 6 | — | LED short leg → GND |
| Fan PWM | 32 | GPIO 12 | Both fans, **blue** wire |
| Ground tie | 14 | — | **Fan supply negative** |

TMP102 `ADD0` → GND sets the I2C address to `0x48`.

### Fan supply (separate 5 V)

| Supply | Goes to |
|---|---|
| +5V | Both fans, **yellow** wire |
| GND | Both fans, **black** wire — *and* Pi pin 14 |

Fan **green** wires (tach) are left disconnected.

Noctua sleeving hides the wire colours; push it back a couple of centimetres
from the connector. The `chromax` versions use single-colour cables, so go by
position: with the keyed tab up and the wires toward you, pin 1 is nearest the
tab — black, yellow, green, blue.

### The one wire people forget

**Pin 14.** The fan supply's ground must tie back to a Pi ground, or GPIO 12's
PWM signal has no reference and the fans run at 100% regardless of duty cycle.
Now that the supplies are separate, it is the easiest wire to leave out.

Grounds are split across pins 6, 9 and 14 so the sensor, LED and fan-supply
returns are on separate contacts.

Pin 32 is on the outer row, second from the far end — easy to miscount.

---

## Required `config.txt`

```ini
#dtparam=audio=on
dtparam=i2c_arm=on
dtoverlay=pwm-2chan,pin=12,func=4,pin2=13,func2=4
```

Three things worth understanding:

- **Onboard audio must be off.** `snd_bcm2835` uses the hardware PWM channels
  for the analog jack. Leave it enabled and `pwm-2chan` conflicts.
- **The pin remap is mandatory** alongside a HiFiBerry board. The overlay
  defaults to GPIO 18/19, which is I2S.
- **`i2c_arm=on` is only half of it.** `/dev/i2c-1` also needs the `i2c-dev`
  module:

  ```bash
  echo "i2c-dev" | sudo tee -a /etc/modules
  ```

  `raspi-config nonint do_i2c 0` does both. Without the module you get
  `Could not open file /dev/i2c-1` even though the dtparam is set.

Verify after reboot:

```bash
ls /sys/class/pwm/pwmchip0
cat /sys/class/pwm/pwmchip0/npwm    # 2
sudo apt install -y i2c-tools
i2cdetect -y 1                      # 48 = TMP102
```

---

## Install

```bash
sudo apt install -y python3-gpiozero python3-lgpio python3-venv i2c-tools
mkdir -p ~/fan_ctl && cd ~/fan_ctl
python3 -m venv --system-site-packages .venv
source .venv/bin/activate
pip install smbus2 rpi-hardware-pwm
```

`--system-site-packages` lets the venv see the apt-installed `gpiozero` and
`lgpio`, which are better from apt than from pip on a Pi.

### Copy in the controller

Clone the repo onto the Pi, or `scp` the two files across:

```bash
# On the Pi
git clone https://github.com/<you>/<repo>.git ~/repo
cp ~/repo/clients/sandy/fan_ctl.py ~/fan_ctl/
```

```powershell
# Or from another machine
scp clients/sandy/fan_ctl.py     sgmustadio@sandy.local:~/fan_ctl/
scp clients/sandy/fan-ctl.service sgmustadio@sandy.local:~/
```

### Test before installing the service

```bash
cd ~/fan_ctl && source .venv/bin/activate
python fan_ctl.py
```

Pinch the sensor to drive it past the low threshold. The fans should kick
briefly to 100%, settle to 50%, and the LED should light dim. `Ctrl-C`
releases the PWM and LED cleanly via the `finally` block.

For a quicker test loop, temporarily lower the thresholds and timings — with
`INTERVAL = 5` and the default `MIN_DWELL = 60`, a de-escalation takes twelve
readings to arrive and it looks like nothing is happening:

```python
LOW_ON,  LOW_OFF  = 27.0, 25.0
HIGH_ON, HIGH_OFF = 28.0, 26.0
INTERVAL   = 5
MIN_DWELL  = 15
```

Put them back before installing the service.

### Install the service

```bash
sudo cp ~/repo/clients/sandy/fan-ctl.service /etc/systemd/system/
sudo nano /etc/systemd/system/fan-ctl.service     # check the ExecStart paths
sudo systemctl daemon-reload
sudo systemctl enable --now fan-ctl
systemctl status fan-ctl
journalctl -u fan-ctl -f
```

Two things about the unit file:

- **`ExecStart` is an absolute path to the venv's interpreter.** systemd does
  not expand `~`, does not source a shell, and has no concept of an activated
  virtualenv. The path hardcodes the username — edit it if yours differs.
- **`User=root`** is needed for the PWM sysfs exports under `/sys/class/pwm`.
  Avoidable with a udev rule, but not worth the complexity on a
  single-purpose machine.

Verify it survives a reboot:

```bash
sudo reboot
# then
systemctl is-enabled fan-ctl      # enabled
systemctl is-active fan-ctl       # active
```

### Updating the script later

```bash
cp ~/repo/clients/sandy/fan_ctl.py ~/fan_ctl/
sudo systemctl restart fan-ctl
```

A `restart` is required — editing the file does nothing to the running
process.

---

## How the control logic works

**Hysteresis.** Separate on and off thresholds per state, so a temperature
hovering at a boundary cannot flap. The dead band between `LOW_OFF` and
`LOW_ON` is where nothing happens.

**Median filter.** Samples every 5 s, decides on the median of the last 6.
Same 30 s effective response as sampling slowly, but a single spurious reading
— a bad I2C transfer, or the cabinet door opening — cannot move it. A median
rejects an outlier outright where a mean would be dragged toward it.

**Asymmetric timing.** Escalation is immediate; de-escalation waits
`MIN_DWELL`. A real thermal event gets an instant response, while normal drift
cannot cause short-cycling. Getting this backwards — applying the dwell to
both directions — means a genuine overheat sits at 50% for a full dwell period
before stepping up.

**Kick-start.** The NF-A14 5V PWM is specified at 0 rpm at 0% duty, so the
fans genuinely stop. Breaking a stationary 140 mm impeller loose takes more
torque than keeping it turning, so `OFF → LOW` goes to 100% for 0.5 s first.
This looks like a bug if you meet it cold; it is not.

**Fail-safe.** Three consecutive sensor read failures escalate to 100% rather
than crashing. And if the process dies outright, `pwm.stop()` releases
GPIO 12 — a 4-pin fan with no PWM signal runs at full speed, so a crash gives
you maximum cooling rather than none. `Restart=always` brings it back either
way.

---

## Tuning

Thresholds were set before the cabinet's real baseline was known. After a few
days:

```bash
# Does it ever actually turn off?
journalctl -u fan-ctl --since "3 days ago" --no-pager | grep -c ' off$'

# Observed range
journalctl -u fan-ctl --since "3 days ago" --no-pager \
  | grep -oE '^[0-9]+\.[0-9]+ C' | sort -n | sed -n '1p;$p'
```

If the `off` count is zero the fans are running permanently and the LED has
stopped carrying information — raise `LOW_ON` until it cycles.

Set `LOW_ON` a couple of degrees above where the cabinet idles, and `HIGH_ON`
a couple below where it peaks under load.

The Pi's own temperature is not the constraint — its SoC throttles at 80 °C
die temperature, far beyond anything a cabinet produces. Check with
`vcgencmd measure_temp`. The AVR's ambient rating is the limit; check its
manual's Specifications section.

---

## PWM notes

25 kHz is the Intel 4-wire spec and what Noctua builds to. Do not lower it —
anything in the audible range produces whine, which defeats the purpose in a
listening room.

From Noctua's PWM white paper, confirming the wiring is sound:

- Maximum current sourced is 5 mA per fan, so two in parallel is 10 mA — well
  within what a GPIO can drive
- No external pull-up needed; the signal is pulled up inside the fan, which is
  why 3.3 V logic works without a level shifter
- The signal is not inverted — 100% duty is maximum speed
- **Connecting 12 V or 24 V to the PWM pin instantly destroys the fan.**
  Only relevant if mixing with 12 V fans on a shared line.

---

## Troubleshooting

| Symptom | Cause |
|---|---|
| Fans run at 100% regardless of duty | Fan supply ground not tied to a Pi ground (pin 14) |
| `/dev/i2c-1` missing | `i2c-dev` module not loaded — see above |
| `OSError` / `Errno 5` reading the sensor | Loose jumper. `Errno 2` means the bus doesn't exist; `Errno 13` is permissions. |
| `pwmchip0` missing | Overlay not loaded, or landed under a `[pi5]`-style conditional in `config.txt` |
| Fans hum but don't spin on `OFF → LOW` | Increase `KICK_DUTY` or `KICK_SECS` |
| Under-voltage warnings | Fan current flowing through the Pi's header — use a separate supply |
| Service runs but nothing happens | `MIN_DWELL` blocking the transition; check the interval ratio |
| LED too bright at night | Lower `LED_DIM`, or use a diffused LED. Colour and diffusion matter more than the resistor value. |
