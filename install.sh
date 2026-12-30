#!/bin/bash
# ============================================================
#  Owl-Stealth installer
#  github.com/OwlRC
# ============================================================
set -euo pipefail

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; RESET='\033[0m'
ok()   { echo -e "  \033[0;32m✅\033[0m $*"; }
info() { echo -e "${YELLOW}[*] $*${RESET}"; }

if [ "$(id -u)" -ne 0 ]; then
    echo -e "${RED}Run as root: sudo ./install.sh${RESET}"; exit 1
fi

SRC="$(cd "$(dirname "$0")" && pwd)"

BIN=/usr/local/bin
LIBDIR=/usr/local/lib/owl-stealth
CFGDIR=/etc/owl-stealth

info "Installing dependencies (tor, proxychains4, curl, nftables, conntrack, iproute2)..."
if command -v apt-get >/dev/null 2>&1; then
    apt-get update -y >/dev/null
    apt-get install -y tor proxychains4 curl nftables conntrack iproute2 >/dev/null
    ok "Dependencies installed"
else
    echo -e "${RED}Non-apt system: install tor, proxychains4, curl, nftables, conntrack, iproute2 manually.${RESET}"
fi

info "Installing library and config..."
install -d -m 755 "$LIBDIR"
install -m 644 "$SRC/lib/lib.sh" "$LIBDIR/lib.sh"
ok "lib.sh -> $LIBDIR/lib.sh"
install -m 644 "$SRC/lib/owl.txt" "$LIBDIR/owl.txt"
ok "owl.txt -> $LIBDIR/owl.txt"

install -d -m 755 "$CFGDIR"
if [ -f "$CFGDIR/owl-stealth.conf" ]; then
    install -m 644 "$SRC/owl-stealth.conf" "$CFGDIR/owl-stealth.conf.default"
    ok "Existing config kept; new default -> $CFGDIR/owl-stealth.conf.default"
else
    install -m 644 "$SRC/owl-stealth.conf" "$CFGDIR/owl-stealth.conf"
    ok "config -> $CFGDIR/owl-stealth.conf"
fi

info "Installing commands..."
for f in stealthon stealthoff stealthcheck; do
    install -m 755 "$SRC/$f" "$BIN/$f"
    ok "$f -> $BIN/$f"
done

# Ensure proxychains points at the Tor SOCKS port (for torsocks/proxychains use).
if [ -f /etc/proxychains4.conf ] && ! grep -qE '^socks5?\s+127\.0\.0\.1\s+9050' /etc/proxychains4.conf; then
    info "Tip: set 'socks5 127.0.0.1 9050' in /etc/proxychains4.conf"
fi

echo ""
ok "Installed. Edit ${CFGDIR}/owl-stealth.conf, then run:  sudo stealthon"
echo -e "  ${YELLOW}Dry-run first:${RESET}  sudo stealthon --dry-run"
