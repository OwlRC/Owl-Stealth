# 📘 Owl-Stealth — Step-by-Step Guide (Install & Use)

A practical walkthrough for setting up and running Owl-Stealth on Kali Linux for
**authorized** pentest OPSEC. Read the **Threat model** section in `README.md` too —
it explains what this does and does not protect.

---

## 0. Before you start

- You need **Kali Linux** (bare metal or a VM).
- You need a **VPN running on the host**, with the **provider's kill switch ON**.
  - If Kali is a **VM**, set the VM network adapter to **NAT** so the VM's traffic
    exits through the host VPN.
- You need **root** (use `sudo`).

> ⚠️ The in-VM kill switch stops *apps* from leaking around Tor. It cannot protect
> you if the **host** VPN drops — that is why the host's own kill switch must be on.

---

## 1. Get the files

```bash
git clone https://github.com/OwlRC/stealthstack
cd stealthstack
```

(Or unzip the release archive and `cd stealthstack`.)

---

## 2. Install

```bash
sudo ./install.sh
```

This installs `tor`, `nftables`, `curl`, `iproute2`, `proxychains4`, `netcat`, and
places the commands:

- `stealthon`   — arm the stack
- `stealthoff`  — disarm and restore
- `stealthcheck`— independent leak test

plus the library in `/usr/local/lib/owl-stealth/` and the config in
`/etc/owl-stealth/owl-stealth.conf`.

---

## 3. Configure

```bash
sudo nano /etc/owl-stealth/owl-stealth.conf
```

Set these for your situation:

| Setting | Recommended | Notes |
|---|---|---|
| `HOST_VPN_MODE` | `1` for VM + host VPN | `0` if the VPN runs inside this machine |
| `KNOWN_REAL_IP` | your real ISP IP | If set, arming is **refused** when the VPN is down |
| `EXPECTED_NOT_COUNTRY` | your home country code (e.g. `US`) | Abort if pre-Tor IP is there |
| `DISABLE_IPV6` | `1` | Strongly recommended |
| `STREAM_ISOLATION` | `1` | New Tor circuit per destination |
| `CLEAR_HISTORY` | `0` | Keep logs for your engagement report |

> 💡 Find your real ISP IP once (VPN **off**): `curl https://api.ipify.org` — put that
> value in `KNOWN_REAL_IP`, then turn the VPN back on. This makes the VPN-down check
> real.

---

## 4. Dry-run first (always)

See exactly what will change, with nothing applied:

```bash
sudo stealthon --dry-run
```

---

## 5. Arm the stack

Connect the host VPN, then:

```bash
sudo stealthon
```

You'll be asked to confirm the VPN is up. On success you'll see
**`OWL-STEALTH FULLY ACTIVE (ENFORCED)`** with your VPN baseline IP and the Tor
exit IP. From this point:

- **Every** TCP app on the box goes through Tor automatically.
- DNS goes through Tor.
- IPv6, stray UDP and anything that can't use Tor is **dropped**.

Skip the prompt with `sudo stealthon --yes`.

---

## 6. Verify (any time)

```bash
sudo stealthcheck
```

It checks: kill switch present, Tor confirmed, exit IP ≠ your VPN IP, DNS via Tor,
no IPv6, UDP blocked. A clean run ends with **`NO LEAKS DETECTED`**.

You can also check manually in a browser: <https://check.torproject.org> and
<https://dnsleaktest.com>.

---

## 7. Run your tools

Normal TCP tools just work (already routed):

```bash
curl https://example.com
nmap -sT -Pn target.example.com        # TCP connect scan (Tor is TCP-only)
```

For tools that do their own DNS/plugins, wrap explicitly with **torsocks**:

```bash
torsocks curl https://check.torproject.org/api/ip
```

> ⚠️ UDP tools (`nmap -sU`, ping) are intentionally dropped — Tor cannot carry UDP.

---

## 8. Disarm and restore

```bash
sudo stealthoff
```

Restores the firewall, DNS (`resolv.conf`), IPv6, `torrc`, and timezone to exactly
how they were, stops Tor, and confirms you're back to VPN-only.

---

## 9. Uninstall (optional)

```bash
sudo ./uninstall.sh
```

---

## Quick reference

```bash
sudo stealthon --dry-run     # preview, change nothing
sudo stealthon               # arm (prompts for VPN confirmation)
sudo stealthon --yes         # arm without prompt
sudo stealthcheck            # leak test
sudo stealthoff              # disarm + restore
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| Arming refused: "VPN is DOWN" | Connect host VPN; verify `KNOWN_REAL_IP` |
| No internet after arming | Expected if host VPN dropped (kill switch). `sudo stealthoff` |
| Tor won't open the port | `sudo journalctl -u tor -n 50` |
| A UDP tool fails | By design — Tor is TCP-only |
| Undo everything | `sudo stealthoff` |

---

*For legal, authorized security work and privacy only. Always have written
authorization before testing systems you don't own.*
