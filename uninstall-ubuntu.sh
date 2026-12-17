#!/bin/bash
# ==============================================================================
# Illumina AVA PC Uninstaller - Ubuntu 22.04/24.04/26.04 LTS (v1.1)
# Removes Illumina, its local state, shortcuts, firewall rules, and certificates
# (system CA store AND Chrome's per-user NSS database). Optionally keeps only
# the GitHub token; the Ubuntu avauser account and shared software stay intact.
# ==============================================================================
set -e

INSTALL_DIR="/opt/illumina"
MACHINE_DIR="/var/lib/illumina"
WAYLAND_EXTENSION_UUID="illumina-window-manager@illumina.local"

if [ "$EUID" -ne 0 ]; then
  echo "  Illumina uninstaller needs administrator (sudo) rights to remove program"
  echo "  files and firewall rules. Please run: sudo ./uninstall-ubuntu.sh"
  exit 1
fi

INTERACTIVE_USER=$(logname 2>/dev/null || echo "$SUDO_USER")
USER_HOME=$(eval echo "~$INTERACTIVE_USER")

echo "=================================================="
echo "   Illumina AVA PC Uninstaller                    "
echo "=================================================="
echo ""
echo "  Continuing permanently deletes Illumina's settings, media, slides,"
echo "  recordings, credentials, and other local state. Chrome, LibreOffice,"
echo "  and the Ubuntu avauser account are not removed."
echo ""
read -p "  Keep only the GitHub token for future installations? [Y/n] (ENTER = Yes): " KEEP_TOKEN_ANSWER
KEEP_TOKEN=true
[[ "$KEEP_TOKEN_ANSWER" =~ ^[nN]$ ]] && KEEP_TOKEN=false

# 1. Stop processes
echo -e "\n==> Stopping Illumina processes..."
pkill -f "$INSTALL_DIR/Illumina" || true
pkill -f "IlluminaKiosk" || true
pkill -f "https://localhost" || true
sleep 2
rm -rf /tmp/IlluminaKiosk* "$USER_HOME/.config/illumina-portal" /home/avauser/.config/illumina-portal

# 2. Remove shortcuts (Cleans up v8.0 FINAL and legacy shortcuts)
echo -e "\n==> Removing shortcuts..."
DESKTOP_DIR="$USER_HOME/Desktop"
AUTOSTART_DIR="$USER_HOME/.config/autostart"

rm -f "$DESKTOP_DIR"/illumina*.desktop 2>/dev/null || true
rm -f "$DESKTOP_DIR"/restart*.desktop 2>/dev/null || true
rm -f "$AUTOSTART_DIR"/illumina*.desktop 2>/dev/null || true
# Also clean up avauser's desktop just in case
rm -f /home/avauser/Desktop/illumina*.desktop 2>/dev/null || true
rm -f /home/avauser/.config/autostart/illumina*.desktop 2>/dev/null || true
# The taskbar-pinned portal launcher lives in the system application menu
rm -f /usr/share/applications/illumina-portal.desktop 2>/dev/null || true

# Remove the native Wayland compositor helper for either installation mode.
for U in "$INTERACTIVE_USER" avauser; do
    id "$U" &>/dev/null || continue
    U_HOME=$(eval echo "~$U")
    EXTENSION_DIR="$U_HOME/.local/share/gnome-shell/extensions/$WAYLAND_EXTENSION_UUID"
    [ -d "$EXTENSION_DIR" ] || continue
    USER_UID=$(id -u "$U")
    if [ -S "/run/user/$USER_UID/bus" ]; then
        sudo -u "$U" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$USER_UID/bus" \
            gnome-extensions disable "$WAYLAND_EXTENSION_UUID" > /dev/null 2>&1 || true
    fi
    rm -rf "$EXTENSION_DIR"
done

# 3. Remove Firewall rules
echo -e "\n==> Removing firewall rules..."
if command -v ufw &> /dev/null; then
    ufw delete allow 443/tcp > /dev/null 2>&1 || true
    ufw delete allow 80/tcp > /dev/null 2>&1 || true
    ufw delete allow 8443/tcp > /dev/null 2>&1 || true
    ufw delete allow 7881/tcp > /dev/null 2>&1 || true
    ufw delete allow 7882/udp > /dev/null 2>&1 || true
fi

# 4. Remove Certificates (system CA store + Chrome's per-user NSS database)
echo -e "\n==> Removing HTTPS certificates..."
rm -f /usr/local/share/ca-certificates/illumina.crt
update-ca-certificates > /dev/null 2>&1 || true
remove_nss_cert() {
    local U="$1"
    local U_HOME
    U_HOME=$(eval echo "~$U" 2>/dev/null)
    [ -f "$U_HOME/.pki/nssdb/cert9.db" ] || return 0
    sudo -u "$U" certutil -d sql:"$U_HOME/.pki/nssdb" -D -n Illumina > /dev/null 2>&1 || true
}
remove_nss_cert "$INTERACTIVE_USER"
[ "$INTERACTIVE_USER" != "avauser" ] && remove_nss_cert "avauser"

# 5. Restore Normal Logon (Disable Auto-Login)
echo -e "\n==> Restoring normal logon screen..."
GDM_CONF="/etc/gdm3/custom.conf"
if [ -f "$GDM_CONF" ]; then
    sed -i "s/^AutomaticLoginEnable=.*/AutomaticLoginEnable=false/" "$GDM_CONF" || true
    sed -i "/^AutomaticLogin=/d" "$GDM_CONF" || true
fi

# 6. Unmask sleep
echo -e "\n==> Restoring sleep settings..."
systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target > /dev/null 2>&1 || true

# 7. Remove Files
echo -e "\n==> Removing application files and machine state..."
rm -rf "$INSTALL_DIR"
rm -f /var/crash/*[Ii]llumina* 2>/dev/null || true
if [ -d "$MACHINE_DIR" ]; then
    if [ "$KEEP_TOKEN" = true ]; then
        find "$MACHINE_DIR" -mindepth 1 -maxdepth 1 ! -name github-token -exec rm -rf {} +
        echo "  All machine state removed except the GitHub token."
    else
        rm -rf "$MACHINE_DIR"
        echo "  All Illumina machine state, including the GitHub token, removed."
    fi
fi

echo ""
echo "=================================================="
echo "   Uninstall complete!                            "
echo "=================================================="
echo "  The next installation will start with fresh Illumina settings."
echo "  Note: The dedicated 'avauser' account was left intact."
echo "  You can safely delete it via 'sudo userdel -r avauser' if needed."
