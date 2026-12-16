#!/usr/bin/env bash
#
# setup-hub.sh — configure a Raspberry Pi as an audio hub with a
#                HiFiBerry DAC2 ADC Pro (or DAC+ ADC Pro).
#
# Safe to re-run: all changes are idempotent.
#
# Usage:
#   ./setup-hub.sh              # install + configure
#   ./setup-hub.sh --no-upgrade # skip apt full-upgrade (faster re-runs)
#
set -euo pipefail

CONFIG_TXT=/boot/firmware/config.txt
CARD=sndrpihifiberry
OVERLAY=hifiberry-dacplusadcpro
INITIAL_GAIN=0.0dB

DO_UPGRADE=1
[[ "${1:-}" == "--no-upgrade" ]] && DO_UPGRADE=0

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m[x] %s\033[0m\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] && die "Run as a normal user, not root. It will sudo when needed."
[[ -f $CONFIG_TXT ]] || die "$CONFIG_TXT not found. Is this Raspberry Pi OS (Bookworm or newer)?"

# ---------------------------------------------------------------- packages ---
say "Updating package lists"
sudo apt-get update

if [[ $DO_UPGRADE -eq 1 ]]; then
    say "Upgrading installed packages (this can take a while)"
    sudo apt-get full-upgrade -y
fi

say "Installing packages"
sudo apt-get install -y alsa-utils sox libsox-fmt-all

# -------------------------------------------------------------- config.txt ---
say "Configuring $CONFIG_TXT"

CHANGED=0

# Comment out onboard audio
if grep -qE '^\s*dtparam=audio=on' "$CONFIG_TXT"; then
    sudo sed -i 's/^\s*dtparam=audio=on/#dtparam=audio=on/' "$CONFIG_TXT"
    echo "  disabled onboard audio"
    CHANGED=1
fi

# Disable HDMI audio on the kms overlay
if grep -qE '^\s*dtoverlay=vc4-kms-v3d\s*$' "$CONFIG_TXT"; then
    sudo sed -i 's/^\s*dtoverlay=vc4-kms-v3d\s*$/dtoverlay=vc4-kms-v3d,noaudio/' "$CONFIG_TXT"
    echo "  added noaudio to vc4-kms-v3d"
    CHANGED=1
fi
if grep -qE '^\s*dtoverlay=vc4-fkms-v3d\s*$' "$CONFIG_TXT"; then
    sudo sed -i 's/^\s*dtoverlay=vc4-fkms-v3d\s*$/dtoverlay=vc4-fkms-v3d,audio=off/' "$CONFIG_TXT"
    echo "  added audio=off to vc4-fkms-v3d"
    CHANGED=1
fi

# Add the HiFiBerry overlay
if ! grep -qE "^\s*dtoverlay=${OVERLAY}" "$CONFIG_TXT"; then
    echo "dtoverlay=${OVERLAY}" | sudo tee -a "$CONFIG_TXT" >/dev/null
    echo "  added dtoverlay=${OVERLAY}"
    CHANGED=1
fi

if [[ $CHANGED -eq 1 ]]; then
    warn "config.txt changed — reboot required."
    warn "Run: sudo reboot     then re-run this script to configure the mixer."
    exit 0
fi

echo "  config.txt already correct"

# ------------------------------------------------------------ persist logs ---
say "Enabling persistent journal"
if [[ ! -d /var/log/journal ]]; then
    sudo mkdir -p /var/log/journal
    sudo systemd-tmpfiles --create --prefix /var/log/journal
    echo "  created /var/log/journal"
else
    echo "  already enabled"
fi

if ! grep -qE '^\s*SystemMaxUse=' /etc/systemd/journald.conf; then
    sudo sed -i 's/^#\?SystemMaxUse=.*/SystemMaxUse=100M/' /etc/systemd/journald.conf
    sudo sed -i 's/^#\?SystemMaxFileSize=.*/SystemMaxFileSize=10M/' /etc/systemd/journald.conf
    sudo systemctl restart systemd-journald
    echo "  capped journal at 100M"
fi

# ------------------------------------------------------------- sound card ---
say "Checking for the sound card"
if ! arecord -l 2>/dev/null | grep -q "$CARD"; then
    die "Capture device '$CARD' not found.
    - Did you reboot after the config.txt changes?
    - Is the HAT seated properly?
    - Try adding 'force_eeprom_read=0' to $CONFIG_TXT
    - Add 'dtdebug=1' and check: dmesg | grep -i hifiberry"
fi
arecord -l | grep "$CARD" | sed 's/^/  /'

# ------------------------------------------------------------------ mixer ---
say "Configuring the mixer"

set_ctl() {
    local ctl="$1" val="$2"
    if amixer -c "$CARD" sset "$ctl" "$val" >/dev/null 2>&1; then
        echo "  $ctl = $val"
    else
        warn "could not set '$ctl' to '$val' (control may differ on your board)"
    fi
}

# Line-level source: no bias voltage.
# NOTE: the physical mic-bias jumpers beside J2 must also be OPEN.
set_ctl 'ADC Mic Bias' 'Mic Bias off'

# On-board unbalanced input (the 3.5mm jack, J2).
# For a balanced source on J4 use:
#   'ADC Left Input'  '{VIN1P, VIN1M}[DIFF]'
#   'ADC Right Input' '{VIN2P, VIN2M}[DIFF]'
set_ctl 'ADC Left Input'  'VINL1[SE]'
set_ctl 'ADC Right Input' 'VINR1[SE]'

# Starting gain. Tune this with check-levels.sh — do not guess.
set_ctl 'PGA Gain Left'  "$INITIAL_GAIN"
set_ctl 'PGA Gain Right' "$INITIAL_GAIN"

say "Saving mixer state"
sudo alsactl store
echo "  saved (restored automatically on boot)"

# ------------------------------------------------------------------- done ---
say "Done"
cat <<EOF

  Next: set the input gain.

    1. Connect your source to the 3.5mm jack (J2) — NOT the RCA jacks,
       which are the DAC output.

    2. Play a loud passage, then run:

         ./check-levels.sh

    3. Adjust until peak amplitude is 0.55-0.70:

         amixer -c $CARD sset 'PGA Gain Left'  '3.0dB'
         amixer -c $CARD sset 'PGA Gain Right' '3.0dB'

    4. Persist it:

         sudo alsactl store

EOF
