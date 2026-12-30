#!/bin/bash
# ============================================================
#  Owl-Stealth uninstaller
#  github.com/OwlRC
# ============================================================
set -euo pipefail
RED='\033[0;31m'; YELLOW='\033[1;33m'; RESET='\033[0m'
ok() { echo -e "  \033[0;32m✅\033[0m $*"; }

if [ "$(id -u)" -ne 0 ]; then
    echo -e "${RED}Run as root: sudo ./uninstall.sh${RESET}"; exit 1
fi

# Tear down first if active.
if [ -f /var/lib/owl-stealth/active ]; then
    echo -e "${YELLOW}[*] Owl-Stealth is active — tearing down first...${RESET}"
    /usr/local/bin/stealthoff || true
fi

for f in stealthon stealthoff stealthcheck; do
    rm -f "/usr/local/bin/$f" && ok "removed /usr/local/bin/$f"
done
rm -rf /usr/local/lib/owl-stealth && ok "removed /usr/local/lib/owl-stealth"

echo -e "${YELLOW}[*] Keeping /etc/owl-stealth (your config) and /var/lib/owl-stealth.${RESET}"
echo -e "    Remove manually if you want them gone:"
echo -e "      sudo rm -rf /etc/owl-stealth /var/lib/owl-stealth"
ok "Uninstalled."
