#!/bin/bash
# Minimal GCC 15.2 multilib upgrade helper for Slackware64 15.0.
# Installs only gcc and gcc-g++; does not touch glibc or binutils.
# Source: Slackware 15.0 TESTING repository.

set -Eeuo pipefail

BASE_URL="https://slackware.uk/slackware/slackware64-15.0/testing/packages/binutils-gcc-glibc"
WORKDIR="${GCC_WORKDIR:-${HOME}/gcc-15.2-slackware15}"
EXPECTED_SIGNER="EC5649DA401E22ABFA6736EF6A4463C040102233"
PACKAGES=(
  "gcc-15.2.0-x86_64-1_slack15.0.txz"
  "gcc-g++-15.2.0-x86_64-1_slack15.0.txz"
)

have_dialog=0
command -v dialog >/dev/null 2>&1 && have_dialog=1

msg() {
  if [[ "$have_dialog" -eq 1 && -t 0 && -t 1 ]]; then
    dialog --title "GCC 15.2 - Slackware 15.0" --msgbox "$1" 14 78
  else
    printf '\n%b\n\n' "$1"
  fi
}

fail() {
  if [[ "$have_dialog" -eq 1 && -t 0 && -t 1 ]]; then
    dialog --title "Error" --msgbox "$1" 10 78 || true
  else
    printf '\nERROR: %b\n' "$1" >&2
  fi
  exit 1
}

safety_notes() {
  local notes
  notes="This helper downloads and installs ONLY two Slackware TESTING packages:\n\n- gcc 15.2.0\n- gcc-g++ 15.2.0\n\nThe installed glibc 2.42 is checked as a prerequisite but is NOT reinstalled. binutils is NOT upgraded.\n\nThe GCC packages provide the compiler and 32/64-bit GCC runtime libraries. Existing GCC language add-on packages are not removed by this script.\n\nTESTING packages are not part of stable Slackware 15.0. The upstream README describes this toolchain as lightly tested. Keep recovery media and a working backup. Programs compiled with GCC 15.2 may not work after rolling back to GCC 11.\n\nDetached signatures are verified against the Slackware signing-key fingerprint previously confirmed on this system. If the key is not in your GPG keyring, verification stops; do not bypass it."
  if [[ "$have_dialog" -eq 1 && -t 0 && -t 1 ]]; then
    dialog --title "Important notes - TESTING packages" --msgbox "$notes" 22 78
  else
    printf '%b\n' "$notes"
    printf 'Press Enter to continue... '
    read -r _ || true
  fi
}

choose_action() {
  if [[ "$have_dialog" -eq 1 && -t 0 && -t 1 ]]; then
    dialog --clear --title "GCC 15.2 - Slackware 15.0" \
      --menu "Choose an action. TESTING packages, not stable." 16 78 5 \
      download "Download and verify only" \
      install "Download, verify and install" \
      notes "Read safety notes" \
      exit "Exit without changes" 2>&1 >/dev/tty
  else
    printf '%s\n' '1) Download and verify only' '2) Download, verify and install' '3) Read safety notes' '4) Exit' >&2
    printf 'Choose [1-4]: ' >&2
    local choice
    read -r choice || choice=4
    case "$choice" in
      1) printf 'download\n' ;;
      2) printf 'install\n' ;;
      3) printf 'notes\n' ;;
      *) printf 'exit\n' ;;
    esac
  fi
}

check_prerequisites() {
  [[ "$(uname -m)" == "x86_64" ]] || fail "This script is only for x86_64 systems."
  [[ -r /etc/slackware-version ]] || fail "Cannot identify Slackware version."
  grep -q 'Slackware 15.0' /etc/slackware-version || fail "This script targets Slackware 15.0 only."
  command -v wget >/dev/null 2>&1 || fail "wget is required."
  command -v tar >/dev/null 2>&1 || fail "tar is required."
  command -v gpg >/dev/null 2>&1 || fail "gpg is required for signature verification."
  compgen -G '/var/log/packages/glibc-2.42-*' >/dev/null ||
    fail "glibc 2.42 is not recorded as installed. This helper will not install or upgrade glibc."
  compgen -G '/var/log/packages/aaa_glibc-solibs-2.42-*' >/dev/null ||
    fail "aaa_glibc-solibs 2.42 is not recorded as installed. Review the glibc installation first."
}

verify_signature() {
  local pkg="$1" status fingerprint
  [[ -s "$pkg.asc" ]] || fail "Missing detached signature: $pkg.asc"
  status="$(gpg --status-fd 1 --verify "$pkg.asc" "$pkg" 2>/dev/null)" ||
    fail "GPG signature verification failed for $pkg."
  fingerprint="$(printf '%s\n' "$status" | awk '$2 == "VALIDSIG" {print toupper($3); exit}')"
  [[ "$fingerprint" == "$EXPECTED_SIGNER" ]] ||
    fail "Signature for $pkg is valid, but the signing-key fingerprint does not match.\nExpected: $EXPECTED_SIGNER\nFound: ${fingerprint:-none}"
}

check_prerequisites

while :; do
  ACTION="$(choose_action)" || exit 0
  case "$ACTION" in
    notes) safety_notes ;;
    download|install) break ;;
    *) clear 2>/dev/null || true; exit 0 ;;
  esac
done

if [[ "$ACTION" == "install" ]]; then
  [[ "$(id -u)" -eq 0 ]] || fail "Installation requires root. Run as root only after reviewing the notes."
  command -v upgradepkg >/dev/null 2>&1 || fail "Slackware upgradepkg command was not found."
fi

mkdir -p "$WORKDIR" || fail "Cannot create work directory: $WORKDIR"
chmod 700 "$WORKDIR" || fail "Cannot secure work directory: $WORKDIR"
cd "$WORKDIR" || fail "Cannot enter work directory: $WORKDIR"

msg "Target: Slackware64 15.0\nSource: Slackware TESTING\n\nOnly gcc 15.2.0 and gcc-g++ 15.2.0 will be downloaded. glibc and binutils will not be changed."

if ! wget -q --https-only --timeout=30 --tries=3 "$BASE_URL/README" -O README.slackware-testing.part; then
  rm -f README.slackware-testing.part
  fail "Could not download the upstream testing README."
fi
[[ -s README.slackware-testing.part ]] || fail "The upstream README is empty."
mv -f README.slackware-testing.part README.slackware-testing

for pkg in "${PACKAGES[@]}"; do
  if ! wget -q --https-only --timeout=30 --tries=3 "$BASE_URL/$pkg" -O "$pkg.part"; then
    rm -f "$pkg.part"
    fail "Download failed: $pkg"
  fi
  [[ -s "$pkg.part" ]] || fail "Downloaded file is empty: $pkg"
  tar -tf "$pkg.part" >/dev/null 2>&1 || fail "Downloaded file is not a readable TXZ archive: $pkg"
  mv -f "$pkg.part" "$pkg"

  if ! wget -q --https-only --timeout=30 --tries=3 "$BASE_URL/$pkg.asc" -O "$pkg.asc.part"; then
    rm -f "$pkg.asc.part"
    fail "Could not download detached signature for $pkg."
  fi
  [[ -s "$pkg.asc.part" ]] || fail "Detached signature is empty for $pkg."
  mv -f "$pkg.asc.part" "$pkg.asc"
  verify_signature "$pkg"
done

msg "Both GCC packages downloaded, archive-checked and signature-verified.\n\nFiles: $WORKDIR\n\nNo packages have been installed yet."

if [[ "$ACTION" == "download" ]]; then
  msg "Download/verification-only mode selected. Nothing has been installed."
  exit 0
fi

WARNING="You are about to upgrade the GCC compiler and C++ runtime using Slackware TESTING packages.\n\nOnly these two packages will be passed to upgradepkg:\n\n${PACKAGES[0]}\n${PACKAGES[1]}\n\nglibc and binutils will NOT be changed. Existing GCC language add-on packages will NOT be removed.\n\nBoth signatures have been verified against the expected Slackware signing-key fingerprint.\n\nProceed only with a tested backup and recovery media."
if [[ "$have_dialog" -eq 1 && -t 0 && -t 1 ]]; then
  dialog --title "WARNING - GCC TESTING upgrade" --yesno "$WARNING" 22 78 || {
    msg "Cancelled. No packages were installed. Files remain in $WORKDIR"
    exit 0
  }
else
  printf '\nWARNING:\n%b\n\nType YES to install these packages: ' "$WARNING"
  read -r answer || answer=""
  [[ "$answer" == "YES" ]] || { msg "Cancelled. No packages were installed."; exit 0; }
fi

for pkg in "${PACKAGES[@]}"; do
  msg "Running upgradepkg for:\n$pkg\n\nReview the command output."
  upgradepkg --install-new "./$pkg" ||
    fail "upgradepkg reported a failure for $pkg. Stop and inspect the system."
done

/sbin/ldconfig || fail "Package commands completed, but ldconfig failed. Inspect the system before rebooting."
msg "GCC 15.2 and gcc-g++ 15.2 upgradepkg operations completed.\n\nBefore rebooting, verify gcc --version, g++ --version, 32/64-bit compilation, and essential applications.\n\nPackages and README remain in:\n$WORKDIR"
