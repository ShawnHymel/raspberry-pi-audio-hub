#!/usr/bin/env python3
"""
Cabinet fan controller.

Reads a TMP102 over I2C, drives two 5V PWM fans from a hardware PWM channel,
and reports state on an LED:

    off            fans off, temperature OK
    dim steady     fans at 50%, a little warm
    1 Hz blink     fans at 100%, too hot - consider opening the cabinet

Thresholds are set conservatively, as an early-warning indicator rather than
a thermal protection limit. The fans are expected to run well before the
equipment is in any difficulty.

Readings are median-filtered to reject spurious samples. State escalates
immediately when the temperature rises and de-escalates only after a dwell
period, so a real thermal event gets an immediate response while normal
drift can't cause short-cycling.
"""

import logging
import statistics
import sys
import time
from collections import deque

import smbus2
from gpiozero import PWMLED
from rpi_hardware_pwm import HardwarePWM

# ----------------------------------------------------------------- config ---
I2C_BUS    = 1
I2C_ADDR   = 0x48          # TMP102 with ADD0 tied to GND
LED_PIN    = 17
LED_DIM    = 0.05          # duty cycle for the "warm" indicator

# Thresholds (°C). Each state has separate on/off points for hysteresis.
#
# These are set deliberately LOW — well below anything the Denon or the Pi
# would struggle with. The intent is early warning: the LED should tell you
# the cabinet is warming up long before it matters, so there is time to open
# the door. Raise them if the fans end up running permanently.
LOW_ON,  LOW_OFF  = 28.0, 26.0
HIGH_ON, HIGH_OFF = 33.0, 31.0

DUTY_LOW, DUTY_HIGH = 50, 100
KICK_DUTY, KICK_SECS = 100, 0.5    # brief full-speed kick to break from standstill

INTERVAL   = 5      # seconds between samples
WINDOW     = 6      # samples in the median filter (6 x 5 s = 30 s)
MIN_DWELL  = 60     # seconds before de-escalating
MAX_FAILS  = 3      # consecutive read failures before failing safe

PWM_CHANNEL = 0     # GPIO 12 via dtoverlay=pwm-2chan,pin=12,func=4
PWM_CHIP    = 0
PWM_HZ      = 25000 # Intel 4-wire fan spec; do not lower (audible whine)

OFF, LOW, HIGH = "off", "low", "high"

# ------------------------------------------------------------------ setup ---
logging.basicConfig(stream=sys.stdout, level=logging.INFO, format="%(message)s")
log = logging.getLogger()

bus = smbus2.SMBus(I2C_BUS)
led = PWMLED(LED_PIN)
pwm = HardwarePWM(pwm_channel=PWM_CHANNEL, hz=PWM_HZ, chip=PWM_CHIP)
pwm.start(0)


def read_temp_c(retries=3):
    """One TMP102 reading in °C, or None if the sensor can't be read."""
    for attempt in range(retries):
        try:
            d = bus.read_i2c_block_data(I2C_ADDR, 0x00, 2)
            raw = (d[0] << 4) | (d[1] >> 4)
            if raw & 0x800:                 # 12-bit two's complement
                raw -= 1 << 12
            return raw * 0.0625             # 0.0625 °C per LSB
        except OSError:
            if attempt == retries - 1:
                return None
            time.sleep(0.05)


def apply(state, previous):
    """Drive the fans and LED for a new state."""
    if state == previous:
        return

    if state == OFF:
        pwm.change_duty_cycle(0)
        led.off()

    elif state == LOW:
        if previous == OFF:
            # Fans need more torque to start than to keep turning.
            pwm.change_duty_cycle(KICK_DUTY)
            time.sleep(KICK_SECS)
        pwm.change_duty_cycle(DUTY_LOW)
        led.value = LED_DIM

    elif state == HIGH:
        pwm.change_duty_cycle(DUTY_HIGH)
        led.blink(on_time=0.5, off_time=0.5)

    log.info(f"state {previous} -> {state}")


def next_state(state, temp, since_change):
    """Decide the next state. Escalation is immediate, de-escalation dwells."""
    if state == OFF and temp >= LOW_ON:
        return LOW
    if state == LOW and temp >= HIGH_ON:
        return HIGH

    if since_change >= MIN_DWELL:
        if state == LOW and temp <= LOW_OFF:
            return OFF
        if state == HIGH and temp <= HIGH_OFF:
            return LOW

    return state


# ------------------------------------------------------------------- main ---
samples = deque(maxlen=WINDOW)
state = OFF
changed_at = time.monotonic()
fails = 0

apply(state, None)

try:
    while True:
        now = time.monotonic()
        raw = read_temp_c()

        if raw is None:
            fails += 1
            log.warning(f"sensor read failed ({fails})")
            if fails >= MAX_FAILS and state != HIGH:
                log.error("sensor unreadable - failing safe to HIGH")
                apply(HIGH, state)
                state, changed_at = HIGH, now
            time.sleep(INTERVAL)
            continue

        fails = 0
        samples.append(raw)
        temp = statistics.median(samples)

        new = next_state(state, temp, now - changed_at)
        if new != state:
            apply(new, state)
            state, changed_at = new, now

        log.info(f"{temp:5.2f} C (raw {raw:5.2f})  {state}")
        time.sleep(INTERVAL)

except KeyboardInterrupt:
    pass
finally:
    pwm.stop()
    led.off()
    bus.close()
