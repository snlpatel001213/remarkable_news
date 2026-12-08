#!/bin/sh
set -eu

# Deploy rmNews (Daily NYT + Washington Post Front-Page Reader) to a reMarkable Paper Pro.
# Usage: ./install_rmnews.sh [host]
# Default host: 10.11.99.1 (USB). Also works with remarkable.local (Wi-Fi/mDNS).

HOST="${1:-${HOST:-10.11.99.1}}"
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BIN_PATH="${SCRIPT_DIR}/renews.arm64"
QMD_PATH="${SCRIPT_DIR}/src/rmNews.qmd"
QML_PATH="${SCRIPT_DIR}/src/NewsApp.qml"

if [ ! -f "${BIN_PATH}" ]; then
    echo "Error: ${BIN_PATH} not found. Build it first (e.g. make renews.arm64)." >&2
    exit 1
fi
if [ ! -f "${QMD_PATH}" ] || [ ! -f "${QML_PATH}" ]; then
    echo "Error: src/rmNews.qmd or src/NewsApp.qml missing." >&2
    exit 1
fi

echo "Checking target device root@${HOST}..."
ARCH="$(ssh "root@${HOST}" uname -m)"
if [ "${ARCH}" != "aarch64" ] && [ "${ARCH}" != "arm64" ]; then
    echo "Error: expected aarch64 reMarkable Paper Pro, got ${ARCH}" >&2
    exit 1
fi

echo "Stopping any previous renews services..."
ssh "root@${HOST}" '
systemctl stop renews.service renews-watch.service renews-daily.timer renews-daily.service 2>/dev/null || true
mkdir -p /home/root/bin /home/root/.config/rmNews/units /home/root/.local/share/remarkable_news
'

echo "Copying renews binary, NewsApp.qml, and rmNews.qmd..."
scp "${BIN_PATH}" "root@${HOST}:/home/root/bin/renews"
scp "${QML_PATH}" "root@${HOST}:/home/root/.config/rmNews/NewsApp.qml"
scp "${QMD_PATH}" "root@${HOST}:/home/root/xovi/exthome/qt-resource-rebuilder/rmNews.qmd"

echo "Installing 08:00 IST timer, passive D-Bus catch-up service, xovi pre-start hook, and uninstall.sh..."
ssh "root@${HOST}" 'sh -eu' <<'REMOTE_EOF'
chmod 755 /home/root/bin/renews

cat > /home/root/.config/rmNews/units/renews-daily.service <<'EOF'
[Unit]
Description=Daily NYT & Washington Post Front-Page Sync (Oneshot)
After=NetworkManager.service

[Service]
Type=oneshot
ExecStart=/home/root/bin/renews -daily-sync -daily-dir /home/root/.local/share/remarkable_news -sync-hour 8 -tz America/Los_Angeles -pdf-dpi 150 -fallback-days 0
EOF

cat > /home/root/.config/rmNews/units/renews-daily.timer <<'EOF'
[Unit]
Description=Daily NYT & Washington Post Sync at 08:00 PT

[Timer]
OnCalendar=*-*-* 08:00:00 America/Los_Angeles
WakeSystem=false
Persistent=false

[Install]
WantedBy=timers.target
EOF

cat > /home/root/.config/rmNews/units/renews-watch.service <<'EOF'
[Unit]
Description=Passive Wi-Fi Catch-Up & Manual Refresh Watcher for Daily News
After=NetworkManager.service

[Service]
ExecStart=/home/root/bin/renews -daily-watch -daily-dir /home/root/.local/share/remarkable_news -sync-hour 8 -tz America/Los_Angeles -pdf-dpi 150 -fallback-days 0 -api-addr 127.0.0.1:17891
Restart=always
RestartSec=15

[Install]
WantedBy=multi-user.target
EOF

cat > /home/root/.config/rmNews/start.sh <<'EOF'
#!/bin/sh
set -eu

NO_BLOCK=0
if [ "${1:-}" = "--no-block" ]; then
    NO_BLOCK=1
fi

cp /home/root/.config/rmNews/units/renews-daily.service /etc/systemd/system/renews-daily.service
cp /home/root/.config/rmNews/units/renews-daily.timer /etc/systemd/system/renews-daily.timer
cp /home/root/.config/rmNews/units/renews-watch.service /etc/systemd/system/renews-watch.service

systemctl daemon-reload
systemctl enable renews-daily.timer renews-watch.service 2>/dev/null || true

if [ "${NO_BLOCK}" -eq 1 ]; then
    systemctl restart --no-block renews-daily.timer renews-watch.service
else
    systemctl restart renews-daily.timer renews-watch.service
fi
EOF
chmod 755 /home/root/.config/rmNews/start.sh

cat > /home/root/.config/rmNews/uninstall.sh <<'EOF'
#!/bin/sh
set -eu

systemctl stop renews-daily.timer renews-daily.service renews-watch.service 2>/dev/null || true
systemctl disable renews-daily.timer renews-watch.service 2>/dev/null || true

rm -f /etc/systemd/system/renews-daily.service
rm -f /etc/systemd/system/renews-daily.timer
rm -f /etc/systemd/system/renews-watch.service
rm -f /home/root/xovi/exthome/qt-resource-rebuilder/rmNews.qmd
rm -f /home/root/xovi/scripts/pre-start/50-remarkable-news.sh
rm -f /home/root/bin/renews
rm -rf /home/root/.config/rmNews
rm -rf /home/root/.local/share/remarkable_news

systemctl daemon-reload 2>/dev/null || true
systemctl restart xochitl 2>/dev/null || true
echo "rmNews completely uninstalled and xochitl restarted."
EOF
chmod 755 /home/root/.config/rmNews/uninstall.sh

if [ -d /home/root/xovi/scripts/pre-start ]; then
    cat > /home/root/xovi/scripts/pre-start/50-remarkable-news.sh <<'EOF'
#!/bin/sh
# Restore rmNews 08:00 IST timer and passive Wi-Fi catch-up watcher when xovi starts after reboot.
if [ -x /home/root/.config/rmNews/start.sh ]; then
    /home/root/.config/rmNews/start.sh --no-block || true
fi
EOF
    chmod 755 /home/root/xovi/scripts/pre-start/50-remarkable-news.sh
fi

/home/root/.config/rmNews/start.sh
systemctl restart xochitl
echo "rmNews installed and xochitl restarted."
REMOTE_EOF
