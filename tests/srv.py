#!/usr/bin/env python3
# Stand-in servers for the Owl-Stealth firewall test (TCP/UDP tag responders).
import socket, sys, threading
def tcp(host, port, tag):
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((host, port)); s.listen(8)
    while True:
        c, _ = s.accept()
        try:
            c.sendall(tag.encode())
            while True:                      # echo for persistent-flow test
                d = c.recv(256)
                if not d: break
                c.sendall(b"ECHO:" + d)
        except Exception: pass
        finally: c.close()
def udp(host, port, tag):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((host, port))
    while True:
        data, addr = s.recvfrom(2048)
        try: s.sendto(tag.encode(), addr)
        except Exception: pass
args = sys.argv[1:]; ts = []
for i in range(0, len(args), 4):
    proto, host, port, tag = args[i], args[i+1], int(args[i+2]), args[i+3]
    t = threading.Thread(target=(tcp if proto == "tcp" else udp),
                         args=(host, port, tag), daemon=True)
    t.start(); ts.append(t)
print("listeners up", flush=True)
for t in ts: t.join()
