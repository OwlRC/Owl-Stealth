# 🛡️ Owl-Stealth — Silent Attack

> **One-command, *enforced* VPN + Tor anonymity stack for Kali Linux.**
> Built for OPSEC on **authorized** penetration tests and privacy research.

![Kali Linux](https://img.shields.io/badge/Kali_Linux-557C94?style=for-the-badge&logo=kali-linux&logoColor=white)
![Tor](https://img.shields.io/badge/Tor-7D4698?style=for-the-badge&logo=tor-project&logoColor=white)
![nftables](https://img.shields.io/badge/nftables-kill_switch-c0392b?style=for-the-badge)
![Shell Script](https://img.shields.io/badge/Shell_Script-121011?style=for-the-badge&logo=gnu-bash&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=for-the-badge)

---

## 📖 What it is

**Owl-Stealth** turns a Kali machine into a transparent **VPN → Tor** gateway with
**a single command**. Unlike a wrapper that only anonymizes commands you remember to
prefix, Owl-Stealth **enforces** anonymity at the network layer:

- **Transparent Tor routing** — *every* TCP connection on the box is forced through
  Tor (`TransPort`), whether or not the app knows about Tor.
- **DNS through Tor** — all DNS is redirected to Tor's `DNSPort`; no plaintext lookups.
- **nftables kill switch** — anything that can't go through Tor (stray UDP, ICMP,
  misbehaving apps) is **dropped, not leaked**. Only the Tor process may talk to the
  network directly.
- **IPv6 disabled** — closes the single most common de-anonymization leak.
- **Conntrack flush at arm time** — connections already open when you arm are
  severed so they can't keep leaking past Tor.
- **VPN check** — records the pre-Tor exit IP, and **refuses to arm** when you've
  told it how to recognize a down VPN (`KNOWN_REAL_IP` / `EXPECTED_NOT_COUNTRY`).
  In the VM model it cannot see the host tunnel, so it warns loudly if that
  detection is left unconfigured — see the [Threat model](#-threat-model--honest-limits).
- **Clean teardown** — every change (firewall, DNS, IPv6, torrc, timezone) is backed
  up and restored exactly by `stealthoff`.
- **`stealthcheck`** — an independent leak tester you can run any time.

> ⚠️ **This is enforcement, not magic.** "Total anonymity" does not exist. Your
> behavior (logins, identifiable traffic, timing) matters as much as your plumbing.
> Read the [Threat model](#-threat-model--honest-limits) before you rely on it.

---

## 🗺️ How the stack works

```
            ┌─────────────────────────── YOUR KALI MACHINE ───────────────────────────┐
            │                                                                          │
 app TCP ──▶│  nftables OUTPUT (nat)  ──▶  redirect ──▶  Tor TransPort 127.0.0.1:9040  │
 app DNS ──▶│  nftables OUTPUT (nat)  ──▶  redirect ──▶  Tor DNSPort  127.0.0.1:5353   │
 anything ─▶│  nftables OUTPUT (filter) ─▶  DROP (kill switch)  ✗  (incl. all IPv6)    │
            │                                   │                                      │
            │                        only the Tor UID may egress                       │
            └───────────────────────────────────┼──────────────────────────────────────┘
                                                 ▼
                                          HOST VPN (NAT)        ← encrypts, hides from ISP
                                                 ▼
                                          Tor network           ← hides VPN IP from target
                                                 ▼
                                             INTERNET            ← sees only a Tor exit node
```

- **ISP** sees only encrypted VPN traffic.
- **VPN provider** sees only Tor traffic (never your destinations).
- **Destination** sees only a **Tor exit node** — never your VPN or real IP.
- **If an app tries to bypass Tor** — the kill switch drops it. No silent leak.

---

## ⚙️ Requirements

| Requirement | Purpose |
|---|---|
| Kali Linux (VM or bare metal) | Operating system |
| `tor` | Tor service (TransPort/DNSPort) |
| `nftables` | Transparent redirect + kill switch |
| `conntrack` | Flush pre-existing connections at arm time |
| `curl`, `iproute2` | IP checks, `ss` |
| VPN active on the **host** (e.g. ProtonVPN) + **host kill switch ON** | First layer + drop protection |
| VMware/VirtualBox in **NAT** mode (if VM) | Routes VM traffic through host VPN |
| `proxychains4` / `torsocks` *(optional)* | Only if you also want to wrap specific tools |

---

## 📦 Installation

```bash
git clone https://github.com/OwlRC/stealthstack
cd stealthstack
sudo ./install.sh
```

`install.sh` installs dependencies and places:

```
/usr/local/bin/stealthon          /usr/local/bin/stealthoff
/usr/local/bin/stealthcheck       /usr/local/lib/owl-stealth/lib.sh
/etc/owl-stealth/owl-stealth.conf
```

Then **edit the config** to match your setup:

```bash
sudo nano /etc/owl-stealth/owl-stealth.conf
```

Most important settings:

| Setting | Meaning |
|---|---|
| `HOST_VPN_MODE` | `1` = VPN on the host (VMware NAT); `0` = VPN inside this machine |
| `KNOWN_REAL_IP` | Your real ISP IP — if set, `stealthon` refuses to arm when the exit IP matches it (VPN is down) |
| `EXPECTED_NOT_COUNTRY` | Abort if the pre-Tor IP geolocates to your home country |
| `DISABLE_IPV6` | Keep `1` (recommended) |
| `STREAM_ISOLATION` | `1` = a fresh Tor circuit per destination |
| `CLEAR_HISTORY` | `0` by default — authorized engagements usually **keep** logs |

---

## 🚀 Usage

**Always dry-run first** — it shows every change and applies nothing:

```bash
sudo stealthon --dry-run
```

Arm the stack:

```bash
sudo stealthon            # prompts you to confirm the host VPN is up
sudo stealthon --yes      # skip the confirmation prompt
```

Verify at any time:

```bash
sudo stealthcheck
```

Tear everything down and restore your system:

```bash
sudo stealthoff
```

### Wrapping individual tools (optional)

Transparent routing already covers normal TCP tools. If you want explicit,
per-tool control (and better DNS-leak handling for plugins/prefetch), use
**torsocks**:

```bash
torsocks curl https://check.torproject.org/api/ip
torsocks nmap -sT -Pn target.example.com      # TCP connect scan only
```

> ⚠️ **Tor is TCP-only.** UDP tools (plain `nmap -sU`, raw ICMP) cannot traverse Tor
> and are **dropped** by the kill switch. That is by design — it prevents leaks.

---

## 🧪 Verification & testing

The firewall logic ships with a reproducible test you can run yourself:

```bash
sudo tests/netns-fwtest.sh
```

It builds the **real** ruleset from `lib.sh` and applies it inside a throwaway
network namespace on an isolated link (nothing on your host network is touched),
then proves with live traffic that it:

- ✅ redirects **all** TCP (any port) to the Tor TransPort,
- ✅ redirects **DNS/53** to the Tor DNSPort (no plaintext DNS),
- ✅ **drops** new non-Tor UDP/ICMP (kill switch),
- ✅ still lets the **Tor process** egress (circuits build),
- ✅ **severs connections opened before arming** (no pre-arm leak),
- ✅ keeps **IPv6** blocked.

In addition, `tor --verify-config` and `nft -c` validate the generated configs
before anything is applied, and `stealthcheck` re-tests the live path (Tor
confirmation, exit-IP vs baseline, DNS path, IPv6 reachability, kill-switch policy).

---

## 🎯 Threat model & honest limits

**What Owl-Stealth protects against**
- An app or script leaking your VPN IP by not using Tor → **dropped**.
- Plaintext DNS revealing your lookups → **redirected through Tor**.
- IPv6 traffic bypassing the IPv4 Tor path → **disabled/blocked**.
- "I forgot to prefix `proxychains`" → **no longer possible; routing is enforced**.

**What it does NOT protect against**
- **VPN dropping at the host.** This runs *inside* the VM. If the host VPN fails,
  the VM's Tor circuits can exit over your real ISP. **You must enable your VPN
  provider's own kill switch on the host** — that is your only drop protection in
  `HOST_VPN_MODE=1`.
- **Behavioral de-anonymization** — logging into personal accounts, reusing
  identifiers, writing style, timing correlation.
- **Global passive adversaries / Tor traffic-confirmation** attacks.
- **Local-network attackers** if `ALLOW_LAN=1` (off by default).
- **Compromise of the machine itself.**

**Design trade-offs worth knowing**
- **VPN → Tor** (this design) hides Tor use from your ISP and hides your IP from the
  Tor entry node, but makes your **VPN provider a trust anchor**. The alternative,
  Tor → VPN, has the opposite trade-offs. Neither is universally "most anonymous" —
  pick per engagement.
- For the strongest isolation, consider **Whonix** or **Tails**, which implement this
  gateway model at the OS level. Owl-Stealth brings a large part of that enforcement
  to a normal Kali box with two commands.

> This project is for **legal** security research, authorized penetration testing,
> and privacy protection only. Always have written authorization before testing any
> system you do not own.

---

## 🗂️ File structure

```
stealthstack/
├── stealthon              ← arm: transparent Tor + kill switch + IPv6 off
├── stealthoff             ← disarm: full restore
├── stealthcheck           ← independent leak tester
├── lib/lib.sh             ← shared library (rules, tor cfg, state, checks)
├── owl-stealth.conf      ← configuration (installed to /etc/owl-stealth/)
├── install.sh             ← installer
├── uninstall.sh           ← uninstaller
├── README.md
└── LICENSE
```

---

## 📋 Troubleshooting

| Symptom | Fix |
|---|---|
| `lib.sh not found` | Run `sudo ./install.sh`, or run from the repo folder |
| `stealthon` aborts: VPN down | Connect the host VPN; check `KNOWN_REAL_IP`/`EXPECTED_NOT_COUNTRY` |
| No internet after arming | Expected if host VPN is down (kill switch). Run `sudo stealthoff` |
| Tor won't open the port | `journalctl -u tor -n50`; check `/etc/tor/torrc` for the Owl-Stealth block |
| A UDP tool "doesn't work" | Tor is TCP-only; UDP is intentionally dropped |
| Want to undo everything | `sudo stealthoff` (restores firewall, DNS, IPv6, torrc, timezone) |

---

## 📜 License

MIT — free to use, modify and distribute with attribution.

## 🦉 by OwlRC — github.com/OwlRC
