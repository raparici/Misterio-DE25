#!/bin/sh
# de25-ftp-setup.sh — give the DE25 the FTP service the original MiSTer has.
# The DE10-Nano MiSTer runs ProFTPD with root login (password 1) over the whole filesystem;
# this installs the same on the DE25 (Ubuntu 22.04): proftpd-core from the ports mirror, the
# drop-in /etc/proftpd/conf.d/de25-mister.conf (kept in this overlay), root allowed through
# /etc/ftpusers, root's password set, service enabled. Run once as root on the board:
#     sudo /usr/local/bin/de25-ftp-setup.sh            (asks for the FTP/root password, default 1)
# Afterwards: ftp://root:1@<the board's name or IP>, passive ports 40000-40100.
# sshd is untouched: Ubuntu's default PermitRootLogin prohibit-password keeps root ssh closed.
set -e
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)"; exit 1; }
HERE=$(dirname "$(readlink -f "$0")")
CONF=/etc/proftpd/conf.d/de25-mister.conf
SRC="$HERE/../../../etc/proftpd/conf.d/de25-mister.conf"       # when run from the overlay tree
[ -f "$SRC" ] || SRC=/tmp/de25-mister.conf                          # when staged by scp
export DEBIAN_FRONTEND=noninteractive
echo "== 1/5 package"
dpkg -s proftpd-core >/dev/null 2>&1 || apt-get install -y -q proftpd-core
echo "== 2/5 config drop-in -> $CONF"
[ -f "$SRC" ] || { echo "config source not found ($SRC)"; exit 1; }
install -m 644 "$SRC" "$CONF"
proftpd -t >/dev/null 2>&1 || { echo "proftpd -t: config check FAILED"; proftpd -t; exit 1; }
echo "== 3/5 allow root over FTP (/etc/ftpusers; backup kept)"
cp -n /etc/ftpusers /etc/ftpusers.bak-de25 2>/dev/null || true
sed -i 's/^root$/# root  -- DE25: root over FTP like the original MiSTer (de25-ftp-setup.sh)/' /etc/ftpusers
echo "== 4/5 root password (the original MiSTer uses 1)"
printf 'FTP/root password [1]: '
read -r PW
[ -n "$PW" ] || PW=1
echo "root:$PW" | chpasswd
echo "== 5/5 service"
systemctl enable --now proftpd >/dev/null 2>&1 || true
systemctl restart proftpd
sleep 1
systemctl is-active proftpd
ss -ltn | grep -q ':21 ' && echo "listening on port 21" || { echo "NOT listening on port 21"; exit 1; }
echo "done: ftp://root@$(hostname -I | awk '{print $1}')  (or the board's name, $(hostname).local)"
