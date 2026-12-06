#!/bin/bash
# latest-firefox Version 1.6.7
# Based on latest-firefox by Ruari Oedegaard, Oslo, Norway.
# Original copyright and license retained.
#
# This script finds the latest Firefox binary package, downloads it,
# repackages it into Slackware format and, when run as root, installs it.

# Copyright 2018 Ruari Oedegaard, Oslo, Norway
# All rights reserved.
#
# Redistribution and use of this script, with or without modification, is
# permitted provided that the following conditions are met:
#
# 1. Redistributions of this script must retain the above copyright
#    notice, this list of conditions and the following disclaimer.
#
# THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
# "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
# LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
# A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
# HOLDER BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
# EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
# PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
# PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
# LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
# NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
# SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

set -euo pipefail

UI_TITLE="Latest Firefox for Slackware"

# Always open a dedicated xterm in a graphical session.
# This also works when launched from Midnight Commander inside another terminal.
# The environment marker prevents recursive xterm launches.
if [ -n "${DISPLAY:-}" ] && [ -z "${LATEST_FIREFOX_XTERM:-}" ]; then
  XTERM_BIN=$(command -v xterm 2>/dev/null || true)
  if [ -z "$XTERM_BIN" ]; then
    printf '%s\n' "ERROR: xterm is required in a graphical session but was not found." >&2
    exit 1
  fi
  SCRIPT_PATH=$(readlink -f -- "$0")
  export LATEST_FIREFOX_XTERM=1
  exec "$XTERM_BIN" -T "$UI_TITLE" -geometry 100x35 -e bash "$SCRIPT_PATH" "$@"
fi

# User interface helpers. The script remains usable without dialog.
DIALOG=${DIALOG:-$(command -v dialog 2>/dev/null || true)}
LOGFILE=""
ACTION="build"
AUTO_INSTALL=N

ui_msg() {
  local message="$1"
  if [ -n "$DIALOG" ] && [ -t 0 ] && [ -t 1 ]; then
    "$DIALOG" --clear --title "$UI_TITLE" --msgbox "$message" 9 68
  else
    printf '\n%s\n\n' "$message"
    [ ! -t 0 ] || read -r -p "Press Enter to continue... " _ || true
  fi
}

ui_error() {
  local message="$1"
  if [ -n "$DIALOG" ] && [ -t 0 ] && [ -t 1 ]; then
    "$DIALOG" --clear --title "$UI_TITLE - Error" --msgbox "$message" 10 70
  else
    printf 'ERROR: %s\n' "$message" >&2
  fi
}

ui_info() {
  local message="$1"
  if [ -n "$DIALOG" ] && [ -t 0 ] && [ -t 1 ]; then
    "$DIALOG" --clear --title "$UI_TITLE" --infobox "$message" 7 68
  else
    printf '%s\n' "$message"
  fi
}

ui_confirm() {
  local message="$1"
  if [ -n "$DIALOG" ] && [ -t 0 ] && [ -t 1 ]; then
    "$DIALOG" --clear --title "$UI_TITLE" --yesno "$message" 10 70
  else
    local answer
    read -r -p "$message [y/N] " answer
    [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
  fi
}

fail() {
  ui_error "$1"
  exit 1
}

# Root can install or build only. Regular users can build packages only.
if [ "${EUID}" -eq 0 ]; then
  if [ "${1:-}" = "-i" ] || [ "${1:-}" = "--install" ]; then
    choice=install
  elif [ -n "$DIALOG" ] && [ -t 0 ] && [ -t 1 ]; then
    choice=$("$DIALOG" --clear --title "$UI_TITLE" \
      --menu "Choose an operation:" 12 68 3 \
      install "Download, build and install/upgrade Firefox" \
      build "Build a Slackware package only" \
      exit "Quit" 3>&1 1>&2 2>&3) || exit 0
  else
    printf '%s\n' "1) Install or upgrade Firefox" "2) Build package only" "3) Exit"
    read -r -p "Select an option [1-3]: " choice
    case "$choice" in 1) choice=install ;; 2) choice=build ;; *) exit 0 ;; esac
  fi
else
  if [ "${1:-}" = "-i" ] || [ "${1:-}" = "--install" ]; then
    fail "Root privileges are required to install or upgrade Firefox."
  fi
  choice=build
fi

case "$choice" in
  install) AUTO_INSTALL=Y ;;
  build) AUTO_INSTALL=N ;;
  *) exit 0 ;;
esac

if [ "$#" -gt 0 ] && { [ "$1" != "-i" ] && [ "$1" != "--install" ]; }; then
  fail "Usage: $0 [-i|--install]"
fi

ARCH=${ARCH:-$(uname -m)}
if [ "$ARCH" = "x86_64" ]; then
  LIBDIRSUFFIX="64"
elif [[ "$ARCH" = i?86 ]]; then
  ARCH=i686
  LIBDIRSUFFIX=""
else
  echo "The architecture $ARCH is not supported." >&2
  exit 1
fi

FFESR=${FFESR:-N}
if [ "$FFESR" = "Y" ]; then
  FFCHANNEL=esr-latest
fi
FFCHANNEL=${FFCHANNEL:-latest}
case "$FFCHANNEL" in
  esr) FFCHANNEL=esr-latest ;;
  beta) FFCHANNEL=beta-latest ;;
esac
FFLANG=${FFLANG:-en-US}

TMP=${TMP:-/tmp}
OUTPUT=${OUTPUT:-/tmp}
BUILD=${BUILD:-1}
TAG=${TAG:-ro}
PKGTYPE=${PKGTYPE:-tgz}
mkdir -p "$TMP" "$OUTPUT"
LOGFILE=$(mktemp "$TMP/latest-firefox.XXXXXX.log")
trap 'rm -f -- "$LOGFILE"' EXIT

FIREFOX_URL="https://download.mozilla.org/?product=firefox-${FFCHANNEL}&os=linux${LIBDIRSUFFIX}&lang=${FFLANG}"
DESKTOP_URL="https://mirrors.slackware.com/slackware/slackware-current/source/xap/mozilla-firefox/firefox.desktop"
SCRIPT="${0##*/}"

# Determine the current release unless VERSION was supplied by the user.
if [ -z "${VERSION:-}" ]; then
  VERSION=$(wget --spider -S --max-redirect 0 "$FIREFOX_URL" 2>&1 \
    | sed -n '/Location: /{s|.*/firefox-\(.*\)\.tar.*|\1|p;q;}') || true
fi
if [ -z "${VERSION:-}" ]; then
  fail "Could not determine the latest Firefox version. Check your Internet connection and try again."
fi
ui_msg "Firefox version detected: $VERSION\n\nArchitecture: $ARCH\nChannel: $FFCHANNEL\nLanguage: $FFLANG\n\nThe script is ready to prepare the Slackware package."

PACKAGE="$OUTPUT/mozilla-firefox-$VERSION-$ARCH-$BUILD$TAG.$PKGTYPE"

# Do not rebuild an already installed identical version.
shopt -s nullglob
INSTALLED=(/var/log/packages/mozilla-firefox-"$VERSION"-*)
if [ "${#INSTALLED[@]}" -gt 0 ]; then
  ui_msg "Firefox $VERSION is already installed.\n\nNo upgrade is required."
  rm -f -- "$LOGFILE"
  exit 0
fi

# A previously built package can still be installed; do not exit before that.
if [ -f "$PACKAGE" ]; then
  ui_msg "A previously built Firefox package was found:\n\n$PACKAGE\n\nThe existing package will be used."
  if [ "$AUTO_INSTALL" = Y ]; then
    if ui_confirm "Install or upgrade Firefox $VERSION now?"; then
      ui_info "Installing Firefox $VERSION. Please wait..."
      if /sbin/upgradepkg --install-new "$PACKAGE" >"$LOGFILE" 2>&1; then
        case "$PACKAGE" in "$TMP"/*) rm -f -- "$PACKAGE" ;; esac
        ui_msg "SUCCESS\n\nFirefox $VERSION was installed or upgraded successfully.\n\nTemporary package files have been removed."
      else
        ui_error "Firefox installation failed. The package has been retained for troubleshooting:\n\n$PACKAGE\n\nInstallation log: $LOGFILE"
        exit 1
      fi
    else
      ui_msg "Installation cancelled. The package was kept at:\n\n$PACKAGE"
    fi
  else
    ui_msg "Package build is already available:\n\n$PACKAGE\n\nIt has been kept because installation was not selected."
  fi
  rm -f -- "$LOGFILE"
  exit 0
fi

# Use a unique work directory and always remove it, including on errors.
REPACKDIR=$(mktemp -d "$TMP/repackage-mozilla-firefox.XXXXXX")
cleanup() {
  rm -rf -- "$REPACKDIR"
  [ -z "$LOGFILE" ] || rm -f -- "$LOGFILE"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$REPACKDIR/pkg" "$REPACKDIR/src"

ui_info "Preparing the Firefox desktop entry..."

# Normalize every desktop-file source to the same filename expected below.
if [ -f "firefox.desktop" ]; then
  cp -f "firefox.desktop" "$REPACKDIR/src/firefox.desktop"
elif [ -f "mozilla-firefox.desktop" ]; then
  cp -f "mozilla-firefox.desktop" "$REPACKDIR/src/firefox.desktop"
elif [ -f /usr/share/applications/mozilla-firefox.desktop ]; then
  cp -f /usr/share/applications/mozilla-firefox.desktop "$REPACKDIR/src/firefox.desktop"
elif [ -f /usr/share/applications/firefox.desktop ]; then
  cp -f /usr/share/applications/firefox.desktop "$REPACKDIR/src/firefox.desktop"
else
  wget -O "$REPACKDIR/src/firefox.desktop" "$DESKTOP_URL"
fi
[ -s "$REPACKDIR/src/firefox.desktop" ] || { echo "ERROR: Firefox desktop file is missing or empty." >&2; exit 1; }

install -m 644 "$0" "$REPACKDIR/src/$SCRIPT"

ui_info "Downloading Firefox $VERSION...\nThis may take several minutes."
FIREFOX_ARCHIVE="$REPACKDIR/src/firefox-$VERSION.tar.bz2"
if [ -f "firefox-$VERSION.tar.bz2" ]; then
  cp -f "firefox-$VERSION.tar.bz2" "$FIREFOX_ARCHIVE"
else
  wget -O "$FIREFOX_ARCHIVE" "https://download.mozilla.org/?product=firefox-${VERSION}&os=linux${LIBDIRSUFFIX}&lang=${FFLANG}"
fi
[ -s "$FIREFOX_ARCHIVE" ] || { echo "ERROR: Firefox archive is missing or empty." >&2; exit 1; }

mkpkg() {
  local target="$1" tarowner="--group 0 --owner 0" compressor
  if find . -type l -print -quit | grep -q .; then
    mkdir -p install
    find . -type l -printf '( cd %h ; rm -rf %f )\n( cd %h ; ln -sf %l %f )\n' -delete > install/symlinks
    if [ -f install/doinst.sh ]; then
      cat install/doinst.sh >> install/symlinks
    fi
    mv install/symlinks install/doinst.sh
  fi
  case "$target" in
    *.tbr) compressor="brotli --quality ${BROTLI_QUALITY:-5}" ;;
    *.tbz) if command -v lbzip2 >/dev/null 2>&1; then compressor=lbzip2; else compressor=bzip2; fi ;;
    *.tgz) if command -v pigz >/dev/null 2>&1; then compressor=pigz; else compressor=gzip; fi ;;
    *.tlz) compressor=lzma ;;
    *.txz) compressor="xz -T0" ;;
    *.tz4) compressor=lz4 ;;
    *.tzo) compressor=lzop ;;
    *) echo "ERROR: Unknown package compression: $target" >&2; exit 1 ;;
  esac
  if [ -x /bin/tar-1.13 ]; then
    /bin/tar-1.13 $tarowner -cvvf- . | $compressor > "$target"
  else
    tar cvvf - . --format gnu --xform 'sx^\./\(\.\)x\1x' --show-stored-names $tarowner | $compressor > "$target"
  fi
  [ -s "$target" ] || { echo "ERROR: Package creation failed." >&2; exit 1; }
  echo "Slackware package created: $target"
}

ui_info "Building the Slackware package...\nPlease wait while Firefox is repackaged."
cd "$REPACKDIR/pkg"
mkdir -p install usr/bin "usr/doc/mozilla-firefox-$VERSION" usr/share/applications \
  usr/share/icons/hicolor/{16x16,32x32,48x48,128x128}/apps \
  "usr/lib$LIBDIRSUFFIX/mozilla" "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL"

cp ../src/firefox.desktop usr/share/applications/
cp "../src/$SCRIPT" "usr/doc/mozilla-firefox-$VERSION/$SCRIPT"
tar xf "$FIREFOX_ARCHIVE" --strip 1 -C "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL"
find "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL" -maxdepth 1 -iname '*.txt' \
  -exec mv -t "usr/doc/mozilla-firefox-$VERSION/" {} +

if [ -d "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/plugins" ]; then
  mv "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/plugins" "usr/lib$LIBDIRSUFFIX/mozilla/"
else
  mkdir -p "usr/lib$LIBDIRSUFFIX/mozilla/plugins"
fi
(
  cd usr/bin
  ln -s "../lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/firefox" firefox
)
if [ -d "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/browser" ]; then
  ( cd "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/browser" && ln -s ../../mozilla/plugins plugins )
else
  ( cd "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL" && ln -s ../mozilla/plugins plugins )
fi

if compgen -G "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/chrome/icons/default/default*.png" >/dev/null; then
  DEFAULTICONPATH="lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/chrome/icons/default"
  ALTICONPATH="lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/icons"
elif compgen -G "usr/lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/browser/chrome/icons/default/default*.png" >/dev/null; then
  DEFAULTICONPATH="lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/browser/chrome/icons/default"
  ALTICONPATH="lib$LIBDIRSUFFIX/firefox-$FFCHANNEL/browser/icons"
else
  echo "ERROR: Unrecognized Firefox icon directory layout." >&2
  exit 1
fi
for size in 16 32 48; do
  ( cd "usr/share/icons/hicolor/${size}x${size}/apps" && ln -s "../../../../../$DEFAULTICONPATH/default${size}.png" firefox.png )
done
( cd usr/share/icons/hicolor/128x128/apps && ln -s "../../../../../$ALTICONPATH/mozicon128.png" firefox.png )

cat > install/doinst.sh <<'EOS'
# Register desktop entries and icons.
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q usr/share/applications
fi
touch -c usr/share/icons/hicolor
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -tq usr/share/icons/hicolor
fi
EOS

cat > install/slack-desc <<'EOD'
               |-----handy-ruler------------------------------------------------------|
mozilla-firefox: mozilla-firefox (Mozilla Firefox Web browser)
mozilla-firefox:
mozilla-firefox: Mozilla Firefox web browser.
mozilla-firefox:
mozilla-firefox: Visit the Mozilla Firefox project online:
mozilla-firefox:   https://www.mozilla.org/firefox/
mozilla-firefox:
mozilla-firefox:
mozilla-firefox:
mozilla-firefox:
EOD

find -L . \
  \( -perm 777 -o -perm 775 -o -perm 750 -o -perm 711 -o -perm 555 -o -perm 511 \) -exec chmod 755 {} \; -o \
  \( -perm 666 -o -perm 664 -o -perm 640 -o -perm 600 -o -perm 444 -o -perm 440 -o -perm 400 \) -exec chmod 644 {} \;

mkpkg "$PACKAGE"

ui_msg "Package creation completed successfully.\n\nPackage: $PACKAGE\n\nThe temporary build directory will be removed automatically."

if [ "$AUTO_INSTALL" = Y ]; then
  if ui_confirm "Firefox $VERSION is ready.\n\nDo you want to install or upgrade it now?"; then
    ui_info "Installing Firefox $VERSION...\nPlease wait. Do not close this window."
    if /sbin/upgradepkg --install-new "$PACKAGE" >"$LOGFILE" 2>&1; then
      # Remove the generated package only after upgradepkg reports success.
      case "$PACKAGE" in
        "$TMP"/*) rm -f -- "$PACKAGE" ;;
      esac
      ui_msg "INSTALLATION SUCCESSFUL\n\nFirefox $VERSION has been installed or upgraded successfully.\n\nThe temporary build directory and package have been removed."
    else
      ui_error "INSTALLATION FAILED\n\nFirefox could not be installed. The package has been retained:\n\n$PACKAGE\n\nLog file: $LOGFILE"
      # Keep the log on failure for diagnosis.
      trap - EXIT
      rm -rf -- "$REPACKDIR"
      exit 1
    fi
  else
    ui_msg "Installation cancelled.\n\nThe package has been kept at:\n\n$PACKAGE"
  fi
else
  ui_msg "PACKAGE BUILD SUCCESSFUL\n\nFirefox $VERSION package created:\n\n$PACKAGE\n\nIt has not been installed."
fi

# The EXIT trap removes temporary source and build files.
