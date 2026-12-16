#!/usr/bin/env python3
"""Minimal HTTP forward proxy (GET/HEAD + CONNECT) on the host, so apt on the tablet can reach
the Debian mirror through the USB network link without host NAT. Listens on the usb0 peer
address only. Usage: scripts/apt-proxy.py <listen-ip> [port]"""
import socket, sys, threading, select

def pipe(a, b):
    socks = [a, b]
    try:
        while True:
            r, _, x = select.select(socks, [], socks, 120)
            if x or not r:
                return
            for s in r:
                d = s.recv(65536)
                if not d:
                    return
                (b if s is a else a).sendall(d)
    finally:
        a.close(); b.close()

def handle(c):
    try:
        head = b''
        while b'\r\n\r\n' not in head:
            d = c.recv(65536)
            if not d:
                c.close(); return
            head += d
        line, rest = head.split(b'\r\n', 1)
        method, target, ver = line.decode('latin1').split(' ')
        if method == 'CONNECT':
            host, port = target.rsplit(':', 1)
            u = socket.create_connection((host, int(port)), timeout=30)
            c.sendall(b'HTTP/1.1 200 Connection established\r\n\r\n')
            body = head.split(b'\r\n\r\n', 1)[1]
            if body:
                u.sendall(body)
        else:
            assert target.startswith('http://')
            hostport, _, path = target[7:].partition('/')
            host, _, port = hostport.partition(':')
            u = socket.create_connection((host, int(port or 80)), timeout=30)
            hdrs = [h for h in rest.split(b'\r\n') if not h.lower().startswith(b'proxy-')]
            u.sendall(f'{method} /{path} {ver}\r\n'.encode() + b'\r\n'.join(hdrs))
        pipe(c, u)
    except Exception as e:
        try:
            c.sendall(b'HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n')
        except Exception:
            pass
        c.close()

ip = sys.argv[1]; port = int(sys.argv[2]) if len(sys.argv) > 2 else 3142
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind((ip, port)); s.listen(32)
print(f'proxy on {ip}:{port}', flush=True)
while True:
    c, _ = s.accept()
    threading.Thread(target=handle, args=(c,), daemon=True).start()
