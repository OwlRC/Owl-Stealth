#!/usr/bin/env python3
# Client helper: connect and print the server tag, or TIMEOUT/REFUSED/OSERR:n.
import socket, sys
proto, host, port = sys.argv[1], sys.argv[2], int(sys.argv[3])
timeout = float(sys.argv[4]) if len(sys.argv) > 4 else 3.0
try:
    if proto == "tcp":
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM); s.settimeout(timeout)
        s.connect((host, port)); print((s.recv(64).decode() or "EMPTY"))
    else:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(timeout)
        s.sendto(b"ping", (host, port)); print((s.recvfrom(64)[0].decode() or "EMPTY"))
except socket.timeout: print("TIMEOUT")
except ConnectionRefusedError: print("REFUSED")
except OSError as e: print("OSERR:%s" % e.errno)
