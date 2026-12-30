#!/usr/bin/env python3
# Opens a TCP connection to (host,port) NOW, reads the greeting, waits
# `wait` seconds (while the caller arms the firewall), then tries to
# exchange data on the SAME socket. Prints LIVE if the pre-existing flow
# still works, or CUT:<reason> if it was severed. Used to prove that
# connections open before `stealthon` are not allowed to keep leaking.
import socket, sys, time
host, port, wait = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
try:
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM); s.settimeout(4)
    s.connect((host, port)); s.recv(64)            # greeting
except Exception as e:
    print("SETUP_FAIL:%s" % e); sys.exit(2)
time.sleep(wait)                                   # caller arms the stack here
try:
    s.sendall(b"ping"); d = s.recv(64)
    print("LIVE" if d.startswith(b"ECHO:") else "CUT:nodata")
except socket.timeout: print("CUT:timeout")
except OSError as e: print("CUT:oserr%s" % e.errno)
