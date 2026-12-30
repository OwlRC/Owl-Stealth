#!/bin/bash
# ============================================================
#  Owl-Stealth shared library
#  github.com/OwlRC
# ------------------------------------------------------------
#  Sourced by: stealthon, stealthoff, stealthcheck
#  Not meant to be executed directly.
# ============================================================

# ---- Strictness (callers may relax locally where needed) ----
set -o pipefail

# ---- Colors / glyphs ---------------------------------------
RESET='\033[0m'; GREEN='\033[0;32m'; RED='\033[0;31m'
YELLOW='\033[1;33m'; GRAY='\033[0;90m'; BOLD='\033[1m'
CHECK="✅"; FAIL="❌"; WARN="⚠️ "; INFO="➜"

# ---- State / paths -----------------------------------------
# Paths honor environment overrides (useful for testing); defaults are
# the production locations.
: "${STATE_DIR:=/var/lib/owl-stealth}"
RESOLV_BACKUP="${STATE_DIR}/resolv.conf.bak"
TORRC_BACKUP="${STATE_DIR}/torrc.bak"
TZ_BACKUP="${STATE_DIR}/timezone.bak"
IPV6_BACKUP="${STATE_DIR}/ipv6.sysctl.bak"
BASELINE_IP_FILE="${STATE_DIR}/baseline_exit_ip"
ACTIVE_FLAG="${STATE_DIR}/active"

: "${TORRC:=/etc/tor/torrc}"
: "${RESOLV:=/etc/resolv.conf}"
TORRC_BEGIN="# >>> OWL-STEALTH >>>"
TORRC_END="# <<< OWL-STEALTH <<<"

# ---- Defaults (overridable via owl-stealth.conf) ----------
TOR_USER=""
TOR_TRANS_PORT=9040
TOR_DNS_PORT=5353
TOR_SOCKS_PORT=9050
VIRT_ADDR_NET="10.192.0.0/10"
STREAM_ISOLATION=1
HOST_VPN_MODE=1
VPN_IFACE_REGEX='^(tun|wg|proton|nordlynx|tap)[0-9]*$'
KNOWN_REAL_IP=""
EXPECTED_NOT_COUNTRY=""
DISABLE_IPV6=1
ALLOW_DHCP=1
ALLOW_LAN=0
CLEAR_HISTORY=0
MANAGE_TIMEZONE=0
TIMEZONE_ANON="UTC"
DRY_RUN=0

# ---- Config loading ----------------------------------------
load_config() {
    local f
    for f in /etc/owl-stealth/owl-stealth.conf \
             "$(dirname "${BASH_SOURCE[0]}")/../owl-stealth.conf"; do
        if [ -f "$f" ]; then
            # shellcheck disable=SC1090
            . "$f"
            return 0
        fi
    done
    return 0
}

# ---- Logging helpers ---------------------------------------
step() { echo -e "${YELLOW}[*] $*${RESET}"; }
ok()   { echo -e "  ${CHECK} $*"; }
bad()  { echo -e "  ${FAIL} $*"; }
warn() { echo -e "  ${WARN}$*"; }
dim()  { echo -e "${GRAY}$*${RESET}"; }
rule() { echo -e "  ${GRAY}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"; }

banner() {
    local color="$1" tag="$2"
    local art="${BASH_SOURCE[0]%/*}/owl.txt"
    echo -e "${color}"
    [ -f "$art" ] && cat "$art"
    echo ""
    echo "  ░██████╗████████╗███████╗ █████╗ ██╗  ████████╗██╗  ██╗  "
    echo "  ██╔════╝╚══██╔══╝██╔════╝██╔══██╗██║  ╚══██╔══╝██║  ██║  "
    echo "  ╚█████╗    ██║   █████╗  ███████║██║     ██║   ███████║  "
    echo "   ╚═══██╗   ██║   ██╔══╝  ██╔══██║██║     ██║   ██╔══██║  "
    echo "  ██████╔╝   ██║   ███████╗██║  ██║███████╗██║   ██║  ██║  "
    echo "  ╚═════╝    ╚═╝   ╚══════╝╚═╝  ╚═╝╚══════╝╚═╝   ╚═╝  ╚═╝  "
    echo -e "${GRAY}  ═══════════════════════════════════════════════════════════${RESET}"
    echo -e "${color}                   ${tag}                ${RESET}"
    echo -e "${GRAY}  ═══════════════════════════════════════════════════════════${RESET}"
    echo ""
}

die() { bad "$*"; exit 1; }

# ---- Pre-flight --------------------------------------------
require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        die "Must run as root (use sudo)."
    fi
}

need_cmd() {
    local c missing=0
    for c in "$@"; do
        if ! command -v "$c" >/dev/null 2>&1; then
            bad "Missing required command: ${c}"
            missing=1
        fi
    done
    return $missing
}

ensure_state_dir() {
    [ "$DRY_RUN" = "1" ] && return 0
    mkdir -p "$STATE_DIR"
    chmod 700 "$STATE_DIR"
}

is_active() { [ -f "$ACTIVE_FLAG" ]; }

# Back up a file ONCE. Never overwrites an existing backup (so an
# interrupted enable + re-run can't clobber the pristine original), and
# does nothing in dry-run. Handles symlinks (systemd-resolved).
backup_file() { # src backup_path
    local src="$1" bak="$2"
    if [ "$DRY_RUN" = "1" ]; then
        dim "    [dry-run] would back up ${src} -> ${bak}"; return 0
    fi
    [ -e "$bak" ] || [ -L "$bak" ] && return 0      # keep the first backup
    [ -e "$src" ] || [ -L "$src" ] && cp -a "$src" "$bak" 2>/dev/null || true
    return 0
}

# ---- Tor user / UID ----------------------------------------
resolve_tor_user() {
    if [ -z "$TOR_USER" ]; then
        if id debian-tor >/dev/null 2>&1; then TOR_USER="debian-tor"
        elif id tor >/dev/null 2>&1; then TOR_USER="tor"
        else TOR_USER="debian-tor"; fi
    fi
}
tor_uid() { id -u "$TOR_USER" 2>/dev/null; }

# ---- Network helpers ---------------------------------------
default_iface() {
    ip route show default 2>/dev/null | awk '/default/{print $5; exit}'
}

# Direct (non-Tor) public IP — only safe to call BEFORE the kill
# switch is installed.
pub_ip_direct() {
    local ip
    ip=$(curl -s --max-time 6 https://api.ipify.org 2>/dev/null \
        | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1)
    [ -z "$ip" ] && ip=$(curl -s --max-time 6 https://icanhazip.com 2>/dev/null \
        | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1)
    echo "$ip"
}

ip_country() {
    local ip="$1"
    curl -s --max-time 6 "https://ipinfo.io/${ip}/country" 2>/dev/null \
        | tr -d '[:space:]'
}

# ---- Timezone ----------------------------------------------
save_and_set_tz() {
    [ "$MANAGE_TIMEZONE" = "1" ] || return 0
    if [ "$DRY_RUN" != "1" ] && [ ! -e "$TZ_BACKUP" ]; then
        timedatectl show --property=Timezone --value 2>/dev/null > "$TZ_BACKUP"
    fi
    run timedatectl set-timezone "$TIMEZONE_ANON"
}
restore_tz() {
    [ "$DRY_RUN" = "1" ] && { dim "    [dry-run] would restore original timezone"; return 0; }
    [ -f "$TZ_BACKUP" ] || return 0
    local orig; orig=$(cat "$TZ_BACKUP")
    [ -n "$orig" ] && timedatectl set-timezone "$orig"
    rm -f "$TZ_BACKUP"
}

# ---- IPv6 --------------------------------------------------
save_ipv6() {
    [ "$DRY_RUN" = "1" ] && return 0
    [ -e "$IPV6_BACKUP" ] && return 0            # keep the first backup
    { echo "net.ipv6.conf.all.disable_ipv6=$(sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || echo 0)"
      echo "net.ipv6.conf.default.disable_ipv6=$(sysctl -n net.ipv6.conf.default.disable_ipv6 2>/dev/null || echo 0)"
    } > "$IPV6_BACKUP"
}
disable_ipv6() {
    [ "$DISABLE_IPV6" = "1" ] || return 0
    save_ipv6
    run sysctl -q -w net.ipv6.conf.all.disable_ipv6=1
    run sysctl -q -w net.ipv6.conf.default.disable_ipv6=1
}
restore_ipv6() {
    [ "$DRY_RUN" = "1" ] && { dim "    [dry-run] would restore IPv6 sysctls"; return 0; }
    [ -f "$IPV6_BACKUP" ] || return 0
    while IFS='=' read -r k v; do
        [ -n "$k" ] && sysctl -q -w "${k}=${v}"
    done < "$IPV6_BACKUP"
    rm -f "$IPV6_BACKUP"
}

# ---- resolv.conf -------------------------------------------
set_resolv_loopback() {
    if [ "$DRY_RUN" = "1" ]; then
        dim "    [dry-run] would set ${RESOLV} -> nameserver 127.0.0.1"
        return 0
    fi
    backup_file "$RESOLV" "$RESOLV_BACKUP"
    # resolv.conf may be a symlink (systemd-resolved); replace it outright.
    rm -f "$RESOLV"
    printf 'nameserver 127.0.0.1\noptions edns0\n' > "$RESOLV"
}
restore_resolv() {
    [ "$DRY_RUN" = "1" ] && { dim "    [dry-run] would restore ${RESOLV}"; return 0; }
    if [ -e "$RESOLV_BACKUP" ] || [ -L "$RESOLV_BACKUP" ]; then
        rm -f "$RESOLV"
        cp -a "$RESOLV_BACKUP" "$RESOLV"
        rm -f "$RESOLV_BACKUP"
    else
        # No backup to restore from: leaving DNS at loopback would break
        # resolution once Tor is down, so fall back to a sane public resolver.
        if grep -q '^nameserver 127.0.0.1' "$RESOLV" 2>/dev/null; then
            printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' > "$RESOLV"
        fi
    fi
}

# ---- torrc -------------------------------------------------
build_torrc_block() {
    local iso=""
    [ "$STREAM_ISOLATION" = "1" ] && iso=" IsolateDestAddr IsolateDestPort"
    cat <<EOF
${TORRC_BEGIN}
VirtualAddrNetworkIPv4 ${VIRT_ADDR_NET}
AutomapHostsOnResolve 1
TransPort 127.0.0.1:${TOR_TRANS_PORT}${iso}
DNSPort 127.0.0.1:${TOR_DNS_PORT}
SocksPort 127.0.0.1:${TOR_SOCKS_PORT}
${TORRC_END}
EOF
}
install_torrc_block() {
    if [ "$DRY_RUN" = "1" ]; then
        dim "    [dry-run] would append Owl-Stealth block to ${TORRC}:"
        build_torrc_block | sed 's/^/        /'
        return 0
    fi
    backup_file "$TORRC" "$TORRC_BACKUP"
    remove_torrc_block quiet          # strip any stale block before appending
    build_torrc_block >> "$TORRC"
}
# $1 = "quiet" only suppresses the dry-run preview message; it must NOT
# re-enable the write during a dry run.
remove_torrc_block() {
    [ -f "$TORRC" ] || return 0
    if [ "$DRY_RUN" = "1" ]; then
        [ "${1:-}" = "quiet" ] || dim "    [dry-run] would strip Owl-Stealth block from ${TORRC}"
        return 0
    fi
    sed -i "/^${TORRC_BEGIN}\$/,/^${TORRC_END}\$/d" "$TORRC"
}
# Prefer restoring the pristine pre-Owl-Stealth torrc; fall back to
# stripping our marker block if no backup exists (robust to a damaged block).
restore_torrc() {
    if [ "$DRY_RUN" = "1" ]; then
        dim "    [dry-run] would restore ${TORRC}"; return 0
    fi
    if [ -e "$TORRC_BACKUP" ]; then
        cp -a "$TORRC_BACKUP" "$TORRC"
        rm -f "$TORRC_BACKUP"
    else
        remove_torrc_block
    fi
}

# ---- nftables ruleset --------------------------------------
# Builds the full transparent-routing + kill-switch ruleset.
build_nft_ruleset() {
    local uid; uid=$(tor_uid)
    [ -z "$uid" ] && { bad "Cannot resolve Tor UID for user '${TOR_USER}'"; return 1; }

    local dhcp_rule="" lan_rule_nat="" lan_rule_filter=""
    if [ "$ALLOW_DHCP" = "1" ]; then
        dhcp_rule='        udp sport 68 udp dport 67 accept'
    fi
    if [ "$ALLOW_LAN" = "1" ]; then
        # NOTE: the Tor virtual range (VIRT_ADDR_NET, inside 10/8) is redirected
        # to Tor *before* this return, so automapped hostnames still use Tor.
        lan_rule_nat='        ip daddr { 172.16.0.0/12, 192.168.0.0/16 } return'
        lan_rule_filter='        ip daddr { 172.16.0.0/12, 192.168.0.0/16 } accept'
    fi

    cat <<EOF
table ip owl_stealth {
    chain prerouting {
        type nat hook prerouting priority -100; policy accept;
    }

    chain output {
        type nat hook output priority -100; policy accept;

        # 1. Tor's own traffic must go out untouched (no redirect loop)
        meta skuid ${uid} return

        # 2. Redirect ALL DNS (incl. loopback 127.0.0.1:53) to Tor DNSPort.
        #    Placed before any loopback 'return' to avoid the classic
        #    resolv.conf=127.0.0.1 DNS-leak pitfall.
        meta l4proto udp udp dport 53 redirect to :${TOR_DNS_PORT}
        meta l4proto tcp tcp dport 53 redirect to :${TOR_DNS_PORT}

        # 3. Tor's virtual-address range -> TransPort (BEFORE any LAN return,
        #    since VIRT_ADDR_NET sits inside 10/8)
        ip daddr ${VIRT_ADDR_NET} meta l4proto tcp redirect to :${TOR_TRANS_PORT}

        # 4. Leave other loopback traffic alone
        oif "lo" return
${lan_rule_nat}

        # 5. Everything else TCP -> Tor TransPort
        meta l4proto tcp redirect to :${TOR_TRANS_PORT}
    }
}

table inet owl_stealth_filter {
    chain input {
        type filter hook input priority 0; policy drop;
        iif "lo" accept
        # Drop IPv6 up front (before any accept could let it through)
        meta nfproto ipv6 drop
        ct state established,related accept
    }

    chain output {
        type filter hook output priority 0; policy drop;

        oif "lo" accept
        # Drop IPv6 up front (before skuid/established could let it through)
        meta nfproto ipv6 drop
        # Tor process may reach the network (its circuits exit here)
        meta skuid ${uid} accept
        # Redirected app traffic now targets loopback
        ip daddr 127.0.0.1/32 accept
${dhcp_rule}
${lan_rule_filter}

        # NOTE: no 'ct state established accept' here on purpose. Connections
        # open at arm time (not NAT-redirected) would otherwise keep leaking
        # straight past Tor. Dropping them forces apps to reconnect through Tor.
        # Kill switch: everything unmatched (new UDP/QUIC, ICMP, non-Tor apps,
        # pre-existing non-Tor flows) is dropped by the policy below.
    }
}
EOF
}

apply_nft() {
    local tmp; tmp=$(mktemp)
    build_nft_ruleset > "$tmp" || { rm -f "$tmp"; return 1; }

    # Always syntax/semantic check first.
    if ! nft -c -f "$tmp"; then
        bad "nftables ruleset failed validation — aborting (no changes applied)"
        rm -f "$tmp"
        return 1
    fi

    if [ "$DRY_RUN" = "1" ]; then
        dim "    [dry-run] ruleset validated; not applied. Preview:"
        sed 's/^/        /' "$tmp"
        rm -f "$tmp"
        return 0
    fi

    # We add two OWN tables (ip owl_stealth, inet owl_stealth_filter) and
    # delete exactly those on teardown, so the rest of the host's ruleset is
    # left untouched — no fragile full-ruleset snapshot/replay needed.
    nft -f "$tmp"
    local rc=$?
    rm -f "$tmp"
    # Flush conntrack so connections open BEFORE arming are re-evaluated:
    # their next packet becomes NEW and is redirected to Tor (or dropped),
    # instead of sailing past the kill switch as an established flow.
    conntrack_flush
    return $rc
}

# Drop all tracked connections (best-effort; conntrack is optional).
conntrack_flush() {
    command -v conntrack >/dev/null 2>&1 && conntrack -F >/dev/null 2>&1 || true
}

flush_nft() {
    # Remove ONLY our two tables; everything else on the host is left as-is.
    if [ "$DRY_RUN" = "1" ]; then
        dim "    [dry-run] would delete Owl-Stealth nft tables"
        return 0
    fi
    nft delete table ip owl_stealth 2>/dev/null || true
    nft delete table inet owl_stealth_filter 2>/dev/null || true
    conntrack_flush
}

# ---- Tor service control -----------------------------------
tor_running() { systemctl is-active --quiet tor 2>/dev/null; }

start_tor() {
    run systemctl restart tor
    local i
    for i in $(seq 1 10); do
        if ss -tlnp 2>/dev/null | grep -qE "127\.0\.0\.1:${TOR_TRANS_PORT}([^0-9]|$)"; then
            return 0
        fi
        sleep 1
    done
    return 1
}
stop_tor() { run systemctl stop tor; }

verify_tor_config() {
    # tor --verify-config returns non-zero on a bad torrc.
    tor --verify-config >/dev/null 2>&1
}

# ---- dry-run-aware command runner --------------------------
run() {
    if [ "$DRY_RUN" = "1" ]; then
        dim "    [dry-run] $*"
        return 0
    fi
    "$@"
}

# ---- Leak checks (used by stealthcheck and stealthon) ------
# These run AFTER enforcement, so they go through Tor.
check_is_tor() {
    local r
    r=$(curl -s --max-time 20 https://check.torproject.org/api/ip 2>/dev/null)
    echo "$r" | grep -q '"IsTor":true'
}
tor_exit_ip() {
    curl -s --max-time 20 https://check.torproject.org/api/ip 2>/dev/null \
        | grep -Eo '"IP":"[^"]+"' | cut -d'"' -f4
}
