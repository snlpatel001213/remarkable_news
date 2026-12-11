#!/bin/sh
set -eu

# Host-side build & deploy script for reMarkable Paper Pro and reMarkable 1/2.
# Usage: ./deploy.sh <source> [host]
#   source: name of a service under services/ (e.g. nyt, nyt-hq, xkcd, cah, wp, uk_tg, garfield)
#   host:   tablet IP or hostname (default: 10.11.99.1, or HOST env var)
# Optional env vars: COOLDOWN (default 3600), KEYWORDS, HOST, NO_BUILD=1

SOURCE="${1:-}"
HOST="${2:-${HOST:-10.11.99.1}}"
COOLDOWN="${COOLDOWN:-3600}"
KEYWORDS="${KEYWORDS:-}"
NO_BUILD="${NO_BUILD:-0}"

if [ -z "${SOURCE}" ]; then
    echo "Usage: ./deploy.sh <source> [host]" >&2
    echo "Available sources:" >&2
    for f in services/*.service; do
        basename "${f}" .service >&2
    done
    exit 1
fi

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
SERVICE_FILE="${SCRIPT_DIR}/services/${SOURCE}.service"

if [ ! -f "${SERVICE_FILE}" ]; then
    echo "Unknown source '${SOURCE}': ${SERVICE_FILE} not found" >&2
    exit 1
fi

echo "Detecting target architecture on root@${HOST}..."
ARCH="$(ssh "root@${HOST}" uname -m)"
case "${ARCH}" in
    aarch64|arm64)
        BIN_NAME="renews.arm64"
        ;;
    armv7*|arm*)
        BIN_NAME="renews.arm"
        ;;
    *)
        echo "Unsupported target architecture: ${ARCH}" >&2
        exit 1
        ;;
esac
echo "Target architecture: ${ARCH} (${BIN_NAME})"

if [ "${NO_BUILD}" != "1" ]; then
    if command -v go >/dev/null 2>&1; then
        echo "Building ${BIN_NAME}..."
        (cd "${SCRIPT_DIR}" && make "${BIN_NAME}")
    elif [ ! -f "${SCRIPT_DIR}/${BIN_NAME}" ]; then
        echo "Error: 'go' is not installed and ${SCRIPT_DIR}/${BIN_NAME} does not exist." >&2
        echo "Install Go 1.22+ (or pre-build ${BIN_NAME}) and retry." >&2
        exit 1
    else
        echo "Using prebuilt ${SCRIPT_DIR}/${BIN_NAME} ('go' not found on PATH)."
    fi
fi

if [ ! -f "${SCRIPT_DIR}/${BIN_NAME}" ]; then
    echo "Error: binary ${SCRIPT_DIR}/${BIN_NAME} not found." >&2
    exit 1
fi

REMOTE_STAGE="/home/root/.cache/remarkable_news-install"
echo "Staging files to root@${HOST}:${REMOTE_STAGE}..."
ssh "root@${HOST}" "rm -rf '${REMOTE_STAGE}' && mkdir -p '${REMOTE_STAGE}'"
scp "${SCRIPT_DIR}/${BIN_NAME}" "${SERVICE_FILE}" "${SCRIPT_DIR}/install.sh" "root@${HOST}:${REMOTE_STAGE}/"

echo "Running installer on root@${HOST}..."
ssh "root@${HOST}" \
    "LOCAL_DIR='${REMOTE_STAGE}' COOLDOWN='${COOLDOWN}' KEYWORDS='${KEYWORDS}' sh '${REMOTE_STAGE}/install.sh' '${SOURCE}' && rm -rf '${REMOTE_STAGE}'"
