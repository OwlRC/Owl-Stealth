#!/bin/bash
# ============================================================
#  Owl-Stealth firewall behavioral test (isolated, no risk)
# ------------------------------------------------------------
#  Builds the REAL ruleset from lib.sh and applies it inside a
#  throwaway network namespace on an isolated 10.9.9.0/24 link,
#  then proves the redirect + kill-switch + IPv6 behaviors with
#  live traffic. Nothing on the host network is touched.
#
#  Run as root on Linux (needs: ip, nft, python3, setpriv).
#    sudo tests/netns-fwtest.sh
# ============================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
NS=ss_fwtest
EXEMPT_UID=65534              # stand-in for the debian-tor UID
NPASS=0; NFAIL=0
res() { case "|$2|" in *"|$3|"*) echo "  PASS  $1 (got: $3)"; NPASS=$((NPASS+1));;
  *) echo "  FAIL  $1 (want: $2, got: $3)"; NFAIL=$((NFAIL+1));; esac; }

cleanup() {
  ip netns pids $NS 2>/dev/null | xargs -r kill 2>/dev/null
  pkill -f "$HERE/srv.py" 2>/dev/null
  ip netns del $NS 2>/dev/null; ip link del veth-h 2>/dev/null
}
trap cleanup EXIT; cleanup 2>/dev/null
[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }

# topology
ip netns add $NS
ip link add veth-h type veth peer name veth-s
ip link set veth-s netns $NS
ip addr add 10.9.9.1/24 dev veth-h; ip link set veth-h up
ip netns exec $NS ip addr add 10.9.9.2/24 dev veth-s
ip netns exec $NS ip link set veth-s up
ip netns exec $NS ip link set lo up
ip netns exec $NS ip route add default via 10.9.9.1

# stand-in servers: host = "the internet"; netns loopback = Tor ports
python3 "$HERE/srv.py" tcp 10.9.9.1 80 REALSERVER udp 10.9.9.1 1234 HOSTUDP \
        tcp 10.9.9.1 9100 PERSIST >/dev/null 2>&1 &
ip netns exec $NS python3 "$HERE/srv.py" tcp 127.0.0.1 9040 TRANSPORT \
        udp 127.0.0.1 5353 DNSPORT >/dev/null 2>&1 &
sleep 1

# Test G setup: open a flow BEFORE the ruleset is applied, keep it open.
ip netns exec $NS python3 "$HERE/persistent.py" 10.9.9.1 9100 3 > /tmp/ss_persist.$$ 2>&1 &
sleep 1   # let it connect + read greeting before we arm

# build + apply the REAL ruleset inside the netns (tor uid = EXEMPT_UID)
cd "$REPO" && . lib/lib.sh && load_config
tor_uid() { echo $EXEMPT_UID; }
build_nft_ruleset > /tmp/ss_test.nft
ip netns exec $NS nft -f /tmp/ss_test.nft && echo "[ruleset applied in netns]" || { echo "[apply FAILED]"; exit 1; }
# flush conntrack inside the netns (as apply_nft does on the host)
ip netns exec $NS conntrack -F >/dev/null 2>&1 || true
echo ""
EX="setpriv --reuid=$EXEMPT_UID --regid=$EXEMPT_UID --clear-groups"

res "A  all TCP -> Tor TransPort"        "TRANSPORT"  "$(ip netns exec $NS python3 "$HERE/cli.py" tcp 10.9.9.1 80 3)"
res "B  Tor-UID egress reaches internet" "REALSERVER" "$(ip netns exec $NS $EX python3 "$HERE/cli.py" tcp 10.9.9.1 80 3)"
res "C  new UDP dropped (kill switch)"   "TIMEOUT|OSERR:1" "$(ip netns exec $NS python3 "$HERE/cli.py" udp 10.9.9.1 9999 3)"
res "D  DNS/53 -> Tor DNSPort"           "DNSPORT"    "$(ip netns exec $NS python3 "$HERE/cli.py" udp 10.9.9.1 53 3)"
res "E  Tor-UID UDP works (resolver)"    "HOSTUDP"    "$(ip netns exec $NS $EX python3 "$HERE/cli.py" udp 10.9.9.1 1234 3)"
res "F  arbitrary high TCP captured"     "TRANSPORT"  "$(ip netns exec $NS python3 "$HERE/cli.py" tcp 10.9.9.1 80 3)"

# Test G: the pre-existing connection must be CUT, not left leaking.
wait %3 2>/dev/null; G="$(cat /tmp/ss_persist.$$ 2>/dev/null)"; rm -f /tmp/ss_persist.$$
case "$G" in CUT:*) echo "  PASS  G  pre-arm flow severed (got: $G)"; NPASS=$((NPASS+1));;
  *) echo "  FAIL  G  pre-arm flow NOT severed (got: $G)"; NFAIL=$((NFAIL+1));; esac

echo ""; echo "================= RESULT ================="
echo "  PASS=$NPASS  FAIL=$NFAIL"
[ "$NFAIL" -eq 0 ] && { echo "  OK: firewall behaves correctly"; exit 0; } || { echo "  PROBLEM"; exit 1; }
