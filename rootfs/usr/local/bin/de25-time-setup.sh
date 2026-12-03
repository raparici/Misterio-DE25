#!/bin/sh
# de25-time-setup.sh — the board's clock the way the original MiSTer keeps it.
#
# Two halves, both taken from the DE10-Nano MiSTer:
#   1. THE TIMEZONE LIVES ON THE CARD. The DE10's /etc/localtime is a symlink to
#      /media/fat/linux/timezone, a TZif2 file (its rule is CET-1CEST,M3.5.0,M10.5.0/3 =
#      Europe/Madrid). Drop a different zoneinfo file there and the board changes zone — no
#      package, no reconfigure, and it travels with the SD card.
#   2. THE CLOCK IS SET AT BOOT FROM THE NETWORK. The DE10 runs `ntpd -g` (/etc/init.d/S49ntp,
#      /etc/ntp.conf = 0-3.pool.ntp.org). Ubuntu 22.04 has systemd-timesyncd instead; the drop-in
#      /etc/systemd/timesyncd.conf.d/de25-mister.conf points it at the same pool.
#
# Why it matters beyond tidiness: Main never syncs time on either board — send_rtc()
# (user_io.cpp:1091) only calls localtime() and packs it into the core's MSM6242B, so the OS
# timezone is the clock the Amiga sees.
#
# Run as root, idempotent:
#     sudo /usr/local/bin/de25-time-setup.sh [Zone/Name]      (default Europe/Madrid)
#
# `timedatectl` will report `Time zone: n/a` afterwards: systemd names the zone by resolving the
#   /etc/localtime symlink under /usr/share/zoneinfo, and ours deliberately points at the card.
#   `date`, glibc and therefore Main are unaffected — /etc/timezone still carries the name. The
#   DE10 shows the same thing. Do not "fix" it with `timedatectl set-timezone`: that replaces
#   the symlink and undoes half of this script.
set -e
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)"; exit 1; }
ZONE="${1:-Europe/Madrid}"
SRC="/usr/share/zoneinfo/$ZONE"
CARD=/media/fat/linux/timezone
[ -f "$SRC" ] || { echo "no zoneinfo for $ZONE ($SRC)"; exit 1; }

echo "== 1/4 timezone -> the card: $ZONE -> $CARD"
mkdir -p /media/fat/linux
install -m 644 "$SRC" "$CARD"
ln -sfn "$CARD" /etc/localtime
echo "$ZONE" > /etc/timezone

echo "== 2/4 timesyncd drop-in"
HERE=$(dirname "$(readlink -f "$0")")
CONF=/etc/systemd/timesyncd.conf.d/de25-mister.conf
SRCCONF="$HERE/../../../etc/systemd/timesyncd.conf.d/de25-mister.conf"   # run from the overlay tree
[ -f "$SRCCONF" ] || SRCCONF=/tmp/de25-timesyncd.conf                    # staged by scp
mkdir -p /etc/systemd/timesyncd.conf.d
if [ -f "$SRCCONF" ]; then install -m 644 "$SRCCONF" "$CONF"; echo "   installed $CONF";
else echo "   NOTE: no drop-in source found — leaving the NTP servers as they are"; fi

echo "== 3/4 enable systemd-timesyncd (this is what sets the clock at boot)"
systemctl enable systemd-timesyncd >/dev/null 2>&1 || true
systemctl restart systemd-timesyncd
sleep 2

echo "== 4/4 result"
ls -l /etc/localtime
echo "   /etc/timezone: $(cat /etc/timezone)"
date "+   local: %Y-%m-%d %H:%M:%S %Z (%z)"
echo "   enabled: $(systemctl is-enabled systemd-timesyncd), active: $(systemctl is-active systemd-timesyncd)"
timedatectl show-timesync --property=ServerName --property=ServerAddress 2>/dev/null | sed 's/^/   /'
timedatectl | grep -E "synchronized|NTP service" | sed 's/^/   /'
