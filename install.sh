#!/bin/sh
set -eu

SOURCE="${1:-}"
if [ -z "${SOURCE}" ]; then
    echo "Usage: sh install.sh <source>" >&2
    echo "Example: sh install.sh nyt" >&2
    exit 1
fi

COOLDOWN="${COOLDOWN:-3600}"
KEYWORDS="${KEYWORDS:-}"
LOCAL_DIR="${LOCAL_DIR:-}"
RELEASE_URL="${RELEASE_URL:-https://github.com/evidlo/remarkable_news/releases/latest/download/release.zip}"
SERVICES_BASE_URL="${SERVICES_BASE_URL:-https://evidlo.github.io/remarkable_news/services}"

BIN_DIR="/home/root/bin"
CONFIG_DIR="/home/root/.config/remarkable_news"
DATA_DIR="/home/root/.local/share/remarkable_news"
XOVI_PRESTART_DIR="/home/root/xovi/scripts/pre-start"
PERSIST_SERVICE="${CONFIG_DIR}/renews.service"
SYSTEMD_SERVICE="/etc/systemd/system/renews.service"

ARCH="$(uname -m)"
case "${ARCH}" in
    aarch64|arm64)
        BIN_NAME="renews.arm64"
        ;;
    armv7*|arm*)
        BIN_NAME="renews.arm"
        ;;
    *)
        echo "Unsupported device architecture: ${ARCH}" >&2
        exit 1
        ;;
esac

is_root_ro() {
    awk '$2 == "/" { ro = 0; split($4, opts, ","); for (i in opts) if (opts[i] == "ro") ro = 1 } END { exit (ro ? 0 : 1) }' /proc/mounts
}

is_etc_volatile() {
    awk '$2 == "/etc" { if ($3 == "overlay" || $3 == "tmpfs") v = 1 } END { exit (v ? 0 : 1) }' /proc/mounts
}

echo "Detected architecture: ${ARCH} (using ${BIN_NAME})"

# Stop running service if present
systemctl stop renews.service 2>/dev/null || true

mkdir -p "${BIN_DIR}" "${CONFIG_DIR}" "${DATA_DIR}"

# Install the architecture-appropriate binary to /home/root/bin/renews
if [ -n "${LOCAL_DIR}" ] && [ -f "${LOCAL_DIR}/${BIN_NAME}" ]; then
    cp "${LOCAL_DIR}/${BIN_NAME}" "${BIN_DIR}/renews"
else
    TMP_DIR="/home/root/.cache/remarkable_news-tmp"
    rm -rf "${TMP_DIR}"
    mkdir -p "${TMP_DIR}"
    trap 'rm -rf "${TMP_DIR}"' EXIT
    wget -O "${TMP_DIR}/release.zip" "${RELEASE_URL}"
    unzip -o "${TMP_DIR}/release.zip" -d "${TMP_DIR}"
    if [ ! -f "${TMP_DIR}/${BIN_NAME}" ]; then
        echo "Release archive did not contain ${BIN_NAME}" >&2
        exit 1
    fi
    cp "${TMP_DIR}/${BIN_NAME}" "${BIN_DIR}/renews"
    rm -rf "${TMP_DIR}"
    trap - EXIT
fi
chmod 755 "${BIN_DIR}/renews"

# Install service template persistently under /home
if [ -n "${LOCAL_DIR}" ] && [ -f "${LOCAL_DIR}/${SOURCE}.service" ]; then
    cp "${LOCAL_DIR}/${SOURCE}.service" "${PERSIST_SERVICE}"
else
    wget -O "${PERSIST_SERVICE}" "${SERVICES_BASE_URL}/${SOURCE}.service"
fi

# Substitute placeholders and normalize binary path
sed -i \
    -e "s|COOLDOWN|${COOLDOWN}|g" \
    -e "s|KEYWORDS|${KEYWORDS}|g" \
    -e "s|/home/root/bin/renews\\.arm|/home/root/bin/renews|g" \
    "${PERSIST_SERVICE}"

# Create RO-safe bind-mount helper (never modifies /dev/root)
cat > "${CONFIG_DIR}/mount-screen.sh" <<'EOF'
#!/bin/sh
set -eu

DATA_DIR="/home/root/.local/share/remarkable_news"
BACKING="${DATA_DIR}/suspended.png"
TARGET="/usr/share/remarkable/suspended.png"

mkdir -p "${DATA_DIR}"
if [ ! -f "${BACKING}" ] && [ -f "${TARGET}" ]; then
    cp "${TARGET}" "${BACKING}"
fi

if ! grep -Fq " ${TARGET} " /proc/self/mountinfo; then
    mount --bind "${BACKING}" "${TARGET}"
fi
EOF
chmod 755 "${CONFIG_DIR}/mount-screen.sh"

# If root filesystem is read-only (e.g. reMarkable Paper Pro), inject ExecStartPre
# to bind-mount a writable backing file from /home over /usr/share/remarkable/suspended.png.
if is_root_ro; then
    echo "Read-only root filesystem detected; using bind-mounted suspended.png on /home"
    if ! grep -Fq "mount-screen.sh" "${PERSIST_SERVICE}"; then
        awk '/^\[Service\]$/ { print; print "ExecStartPre=/home/root/.config/remarkable_news/mount-screen.sh"; next } { print }' \
            "${PERSIST_SERVICE}" > "${PERSIST_SERVICE}.tmp"
        mv "${PERSIST_SERVICE}.tmp" "${PERSIST_SERVICE}"
    fi
fi

# Create start helper (safe to re-run after reboots on tmpfs /etc devices)
cat > "${CONFIG_DIR}/start.sh" <<'EOF'
#!/bin/sh
set -eu

NO_BLOCK=0
if [ "${1:-}" = "--no-block" ]; then
    NO_BLOCK=1
fi

CONFIG_DIR="/home/root/.config/remarkable_news"
PERSIST_SERVICE="${CONFIG_DIR}/renews.service"
SYSTEMD_SERVICE="/etc/systemd/system/renews.service"

if awk '$2 == "/" { ro = 0; split($4, opts, ","); for (i in opts) if (opts[i] == "ro") ro = 1 } END { exit (ro ? 0 : 1) }' /proc/mounts; then
    "${CONFIG_DIR}/mount-screen.sh"
fi

cp "${PERSIST_SERVICE}" "${SYSTEMD_SERVICE}"
systemctl daemon-reload
systemctl enable renews.service 2>/dev/null || true

if [ "${NO_BLOCK}" -eq 1 ]; then
    systemctl restart --no-block renews.service
else
    systemctl restart renews.service
fi
EOF
chmod 755 "${CONFIG_DIR}/start.sh"

# Create stop helper (stops service and unmounts bind-mounted suspended.png)
cat > "${CONFIG_DIR}/stop.sh" <<'EOF'
#!/bin/sh
set -eu

TARGET="/usr/share/remarkable/suspended.png"

systemctl stop renews.service 2>/dev/null || true
systemctl disable renews.service 2>/dev/null || true

if grep -Fq " ${TARGET} " /proc/self/mountinfo; then
    umount "${TARGET}"
fi
EOF
chmod 755 "${CONFIG_DIR}/stop.sh"

# Create uninstall helper
cat > "${CONFIG_DIR}/uninstall.sh" <<'EOF'
#!/bin/sh
set -eu

CONFIG_DIR="/home/root/.config/remarkable_news"
DATA_DIR="/home/root/.local/share/remarkable_news"
XOVI_HOOK="/home/root/xovi/scripts/pre-start/50-remarkable-news.sh"

if [ -x "${CONFIG_DIR}/stop.sh" ]; then
    "${CONFIG_DIR}/stop.sh" || true
fi

rm -f /etc/systemd/system/renews.service
rm -f "${XOVI_HOOK}"
rm -f /home/root/bin/renews
rm -rf "${CONFIG_DIR}" "${DATA_DIR}"
systemctl daemon-reload 2>/dev/null || true
echo "remarkable_news uninstalled."
EOF
chmod 755 "${CONFIG_DIR}/uninstall.sh"

# Integrate with xovi tethered startup if present (restores service & bind mount on /home/root/xovi/start)
if [ -d "${XOVI_PRESTART_DIR}" ]; then
    cat > "${XOVI_PRESTART_DIR}/50-remarkable-news.sh" <<'EOF'
#!/bin/sh
# Restore remarkable_news bind mount and systemd service when xovi starts after a reboot.
if [ -x /home/root/.config/remarkable_news/start.sh ]; then
    /home/root/.config/remarkable_news/start.sh --no-block || true
fi
EOF
    chmod 755 "${XOVI_PRESTART_DIR}/50-remarkable-news.sh"
    echo "Installed xovi pre-start hook at ${XOVI_PRESTART_DIR}/50-remarkable-news.sh"
elif is_etc_volatile; then
    echo "Note: /etc is on a volatile overlay and clears on reboot."
    echo "Run /home/root/.config/remarkable_news/start.sh after a reboot to re-enable renews."
fi

# Start the service now
"${CONFIG_DIR}/start.sh"

echo "remarkable_news (${SOURCE}) installed and running."
echo "View logs with: journalctl --unit renews -f"
