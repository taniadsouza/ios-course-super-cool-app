#!/usr/bin/env bash
#
# Cloud Agent install script for the ios-course-super-cool-app repository.
#
# This repository is a UIKit iOS app (Xcode project). Building, running, or
# UI-testing the app requires macOS + Xcode + the iOS Simulator, which Cursor
# Cloud Agents (Linux x86_64) cannot provide. What this script *can* provide is
# the official open-source Swift toolchain so agents can work with the Swift
# language on Linux: compile/run Swift programs, parse and syntax-check the
# repository's `.swift` sources, and build any SwiftPM packages that get added.
#
# The script is idempotent: if a matching Swift toolchain is already present
# (for example, baked into an environment snapshot), it exits early instead of
# re-downloading the ~1 GB toolchain.

set -euo pipefail

SWIFT_VERSION="6.3.3"
SWIFT_SIGNING_KEY="52BB7E3DE28A71BE22EC05FFEF80A866B47A981F"
SWIFT_WEBROOT="https://download.swift.org"

log() { printf '[install] %s\n' "$*"; }

# --- Fast path: skip if the pinned toolchain is already installed ------------
if command -v swift >/dev/null 2>&1; then
  if swift --version 2>/dev/null | grep -q "Swift version ${SWIFT_VERSION}"; then
    log "Swift ${SWIFT_VERSION} already installed:"
    swift --version || true
    exit 0
  fi
  log "A different Swift version is present; installing ${SWIFT_VERSION}."
fi

# --- Determine platform ------------------------------------------------------
if [ ! -r /etc/os-release ]; then
  log "ERROR: /etc/os-release not found; cannot determine Ubuntu version."
  exit 1
fi
# shellcheck disable=SC1091
. /etc/os-release
UBUNTU_VERSION="${VERSION_ID:-}"
if [ "${ID:-}" != "ubuntu" ]; then
  log "ERROR: this script targets Ubuntu (found ID='${ID:-unknown}')."
  exit 1
fi

ARCH_NAME="$(dpkg --print-architecture)"
case "$ARCH_NAME" in
  amd64) OS_ARCH_SUFFIX="" ;;
  arm64) OS_ARCH_SUFFIX="-aarch64" ;;
  *) log "ERROR: unsupported architecture: '$ARCH_NAME'"; exit 1 ;;
esac

SWIFT_PLATFORM="ubuntu${UBUNTU_VERSION}"
SWIFT_PLATFORM_NODOT="ubuntu${UBUNTU_VERSION//./}"
SWIFT_BRANCH="swift-${SWIFT_VERSION}-release"
SWIFT_RELEASE="swift-${SWIFT_VERSION}-RELEASE"
SWIFT_WEBDIR="${SWIFT_WEBROOT}/${SWIFT_BRANCH}/${SWIFT_PLATFORM_NODOT}${OS_ARCH_SUFFIX}"
SWIFT_BIN_URL="${SWIFT_WEBDIR}/${SWIFT_RELEASE}/${SWIFT_RELEASE}-${SWIFT_PLATFORM}${OS_ARCH_SUFFIX}.tar.gz"
SWIFT_SIG_URL="${SWIFT_BIN_URL}.sig"

# --- Install runtime dependencies (mirrors the official swift docker image) --
log "Installing system dependencies via apt ..."
export DEBIAN_FRONTEND=noninteractive
sudo -E apt-get -q update
sudo -E apt-get -q install -y --no-install-recommends \
  binutils \
  ca-certificates \
  curl \
  git \
  gnupg2 \
  libc6-dev \
  libcurl4-openssl-dev \
  libedit2 \
  libgcc-13-dev \
  libncurses-dev \
  libpython3-dev \
  libsqlite3-0 \
  libstdc++-13-dev \
  libxml2-dev \
  libz3-dev \
  pkg-config \
  tzdata \
  unzip \
  zlib1g-dev

# --- Download, verify, and unpack the toolchain ------------------------------
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

log "Downloading Swift ${SWIFT_VERSION} for ${SWIFT_PLATFORM}${OS_ARCH_SUFFIX} ..."
log "  ${SWIFT_BIN_URL}"
curl -fSL --retry 4 --retry-delay 4 "$SWIFT_BIN_URL" -o "$WORKDIR/swift.tar.gz"
curl -fSL --retry 4 --retry-delay 4 "$SWIFT_SIG_URL" -o "$WORKDIR/swift.tar.gz.sig"

log "Verifying the toolchain signature ..."
export GNUPGHOME="$WORKDIR/gnupg"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
gpg --batch --quiet --keyserver keyserver.ubuntu.com --recv-keys "$SWIFT_SIGNING_KEY"
gpg --batch --verify "$WORKDIR/swift.tar.gz.sig" "$WORKDIR/swift.tar.gz"

log "Unpacking the toolchain into / ..."
# --strip-components=1 merges the archive's usr/ tree into the system prefix so
# swift/swiftc land on the default PATH (mirrors the official swift image).
sudo tar -xzf "$WORKDIR/swift.tar.gz" --directory / --strip-components=1
sudo chmod -R o+r /usr/lib/swift

log "Swift installation complete:"
swift --version
