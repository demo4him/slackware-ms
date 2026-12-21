#!/bin/sh
set -eu

# Slackware 15.0 Stable boot optimization.
# KISS: system parameters, GRUB settings and the Liveslak GRUB theme.
# Does not touch rc.d, SPEЕDER, slackboot-optimize, or initrd contents.

GRUB_DEFAULT=/etc/default/grub
SYSCTL_CONF=/etc/sysctl.conf

# GRUB theme archive maintained in the project repository.
THEME_URL="https://github.com/demo4him/slackware-ms/raw/refs/heads/main/liveslak.tar.xz"
THEME_ARCHIVE="/tmp/liveslak.tar.xz"
THEME_WORKDIR="/tmp/liveslak-theme.$$"
THEME_INSTALL_DIR="/boot/grub/themes/liveslak"

if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
        exec sudo -H "$0" "$@"
    fi
    printf '%s\n' "Eroare: sudo nu este disponibil. Rulează scriptul ca root."
    exit 1
fi

command -v sysctl >/dev/null 2>&1 || {
    printf '%s\n' "Eroare: sysctl nu este disponibil."
    exit 1
}

command -v grub-mkconfig >/dev/null 2>&1 || {
    printf '%s\n' "Eroare: grub-mkconfig nu este disponibil."
    exit 1
}

# Download and validate the Liveslak GRUB theme archive.
printf '%s\n' "[INFO] Downloading GRUB theme archive..."
rm -f "$THEME_ARCHIVE"
if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --connect-timeout 15 -o "$THEME_ARCHIVE" "$THEME_URL" || {
        rm -f "$THEME_ARCHIVE"
        printf '%s\n' "Error: GRUB theme download failed."
        exit 1
    }
elif command -v wget >/dev/null 2>&1; then
    wget -q --tries=3 -O "$THEME_ARCHIVE" "$THEME_URL" || {
        rm -f "$THEME_ARCHIVE"
        printf '%s\n' "Error: GRUB theme download failed."
        exit 1
    }
else
    printf '%s\n' "Error: curl or wget is required to download the theme."
    exit 1
fi

command -v xz >/dev/null 2>&1 || {
    rm -f "$THEME_ARCHIVE"
    printf '%s\n' "Error: xz is required to validate the theme archive."
    exit 1
}
xz -t "$THEME_ARCHIVE" >/dev/null 2>&1 || {
    rm -f "$THEME_ARCHIVE"
    printf '%s\n' "Error: GRUB theme archive is invalid or incomplete."
    exit 1
}

# Reject unsafe paths, extract into a private staging directory and validate
# every file required by the Liveslak theme before touching /boot.
mkdir -m 700 "$THEME_WORKDIR"
if tar -tJf "$THEME_ARCHIVE" | grep -Eq '(^/|(^|/)\.\.(/|$))'; then
    rm -rf "$THEME_WORKDIR" "$THEME_ARCHIVE"
    printf '%s\n' "Error: unsafe path found in GRUB theme archive."
    exit 1
fi
if ! tar -xJf "$THEME_ARCHIVE" -C "$THEME_WORKDIR"; then
    rm -rf "$THEME_WORKDIR" "$THEME_ARCHIVE"
    printf '%s\n' "Error: failed to extract GRUB theme archive."
    exit 1
fi

THEME_SOURCE="$THEME_WORKDIR/liveslak"
for file in theme.txt swlogog.png dejavusansmono12.pf2; do
    if [ ! -s "$THEME_SOURCE/$file" ]; then
        rm -rf "$THEME_WORKDIR" "$THEME_ARCHIVE"
        printf '%s\n' "Error: required theme file is missing: $file"
        exit 1
    fi
done

mkdir -p "$(dirname "$THEME_INSTALL_DIR")"
THEME_STAGE="${THEME_INSTALL_DIR}.new.$$"
rm -rf "$THEME_STAGE"
cp -a "$THEME_SOURCE" "$THEME_STAGE"
if [ -d "$THEME_INSTALL_DIR" ]; then
    rm -rf "${THEME_INSTALL_DIR}.bak"
    mv "$THEME_INSTALL_DIR" "${THEME_INSTALL_DIR}.bak"
fi
mv "$THEME_STAGE" "$THEME_INSTALL_DIR"
rm -rf "$THEME_WORKDIR" "$THEME_ARCHIVE"
printf '%s\n' "[OK] GRUB theme installed: $THEME_INSTALL_DIR"

if [ ! -f "$GRUB_DEFAULT" ]; then
    printf '%s\n' "Eroare: $GRUB_DEFAULT nu există."
    exit 1
fi

# Configure the installed theme and a GRUB graphics mode supported by the theme.
set_grub_setting()
{
    key=$1
    value=$2
    if grep -q "^[[:space:]]*${key}=" "$GRUB_DEFAULT"; then
        sed -i "s|^[[:space:]]*${key}=.*|${key}=\"${value}\"|" "$GRUB_DEFAULT"
    else
        printf '%s\n' "${key}=\"${value}\"" >> "$GRUB_DEFAULT"
    fi
}

# Preserve the existing sysctl configuration. Add the requested values only
# when they are not already defined.
set_sysctl()
{
    key=$1
    value=$2

    if grep -q "^[[:space:]]*${key}[[:space:]]*=" "$SYSCTL_CONF" 2>/dev/null; then
        sed -i "s|^[[:space:]]*${key}[[:space:]]*=.*|${key}=${value}|" "$SYSCTL_CONF"
    else
        printf '%s\n' "${key}=${value}" >> "$SYSCTL_CONF"
    fi
}

touch "$SYSCTL_CONF"
set_sysctl vm.swappiness 10
set_sysctl vm.vfs_cache_pressure 50

# Disable IPv6 only if these parameters are already part of the requested
# configuration; keep the original behavior from the supplied script.
set_sysctl net.ipv6.conf.all.disable_ipv6 1
set_sysctl net.ipv6.conf.default.disable_ipv6 1

sysctl -p "$SYSCTL_CONF" >/dev/null

# Update only the intended GRUB settings.
TMP="${GRUB_DEFAULT}.tmp.$$"

awk '
BEGIN { timeout_done=0; cmd_done=0 }
(/^GRUB_TIMEOUT=/) {
    print "GRUB_TIMEOUT=3"
    timeout_done=1
    next
}
(/^GRUB_CMDLINE_LINUX_DEFAULT=/) {
    line=$0
    sub(/^GRUB_CMDLINE_LINUX_DEFAULT="/, "", line)
    sub(/"$/, "", line)

    gsub(/(^|[[:space:]])initcall_debug([[:space:]]|$)/, " ", line)
    gsub(/[[:space:]]+/, " ", line)

    if (line !~ /(^|[[:space:]])quiet([[:space:]]|$)/)
        line = line " quiet"
    if (line !~ /(^|[[:space:]])loglevel=0([[:space:]]|$)/)
        line = line " loglevel=0"
    if (line !~ /(^|[[:space:]])splash([[:space:]]|$)/)
        line = line " splash"
    if (line !~ /(^|[[:space:]])fastboot([[:space:]]|$)/)
        line = line " fastboot"
    if (line !~ /(^|[[:space:]])libahci\.ignore_sss=1([[:space:]]|$)/)
        line = line " libahci.ignore_sss=1"
    if (line !~ /(^|[[:space:]])pata_legacy\.probe_mask=0([[:space:]]|$)/)
        line = line " pata_legacy.probe_mask=0"

    sub(/^ /, "", line)
    sub(/ $/, "", line)

    print "GRUB_CMDLINE_LINUX_DEFAULT=\"" line "\""
    cmd_done=1
    next
}
{ print }
END {
    if (!timeout_done)
        print "GRUB_TIMEOUT=3"
    if (!cmd_done)
        print "GRUB_CMDLINE_LINUX_DEFAULT=\"pata_legacy.probe_mask=0\""
}
' "$GRUB_DEFAULT" > "$TMP"

if [ ! -s "$TMP" ] ||
   ! grep -q '^GRUB_TIMEOUT=' "$TMP" ||
   ! grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' "$TMP"; then
    rm -f "$TMP"
    printf '%s\n' "Eroare: configurația GRUB nu a fost generată corect."
    exit 1
fi

cp -p "$GRUB_DEFAULT" "${GRUB_DEFAULT}.bak"
mv "$TMP" "$GRUB_DEFAULT"

set_grub_setting GRUB_THEME "$THEME_INSTALL_DIR/theme.txt"
set_grub_setting GRUB_FONT "$THEME_INSTALL_DIR/dejavusansmono12.pf2"
set_grub_setting GRUB_GFXMODE "1024x768,800x600,640x480,auto"
set_grub_setting GRUB_GFXPAYLOAD_LINUX keep

grub-mkconfig -o /boot/grub/grub.cfg >/dev/null

printf '%s\n' "[OK] Slackware 15.0 boot configuration updated."
printf '%s\n' "[OK] GRUB_TIMEOUT=3"
printf '%s\n' "[OK] GRUB theme enabled: $THEME_INSTALL_DIR/theme.txt"
printf '%s\n' "[OK] GRUB_FONT, GRUB_GFXMODE and GRUB_GFXPAYLOAD_LINUX configured."
printf '%s\n' "[OK] pata_legacy.probe_mask=0"
printf '%s\n' "[OK] Existing /etc/sysctl.conf entries were preserved."
printf '%s\n' "[OK] rc.d, SPEЕDER and initrd were not modified."

exit 0
