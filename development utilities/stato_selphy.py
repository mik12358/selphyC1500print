#!/usr/bin/env python3
"""Watches a SELPHY CP1500 while it prints, reading only: nothing is printed or changed.

Usage:  python3 stato_selphy.py [printer IP]      (Ctrl-C to stop)

Every second it writes, side by side and only when something changes:
  CPNP   the printer's own status over Canon's protocol (UDP 8609, no session opened)
  IPP    the printer's own status over the standard protocol (ipptool)
  MAC    what the Mac's print queues say (lpstat)
Everything is also saved in stato_selphy.log on the Desktop (or in the current folder).
"""
import os, re, socket, struct, subprocess, sys, time

PORT = 8609
STATE = {1: "idle", 2: "busy", 241: "error"}
PAPER = {1: "none", 2: "Card", 3: "L", 4: "Postcard"}
POWER = {0: "mains", 1: "battery", 2: "USB"}
ERROR = {0: "no error", 0x10101: "out of paper", 0x10102: "no paper cassette",
         0x10103: "paper and ink cassette do not match", 0x10201: "ink used up",
         0x10202: "no ink cassette", 0xFF0104: "paper jam"}
packet = 0


def ask(sock, address, command, payload=b"", wait=1.0):
    """Sends one read-only request; returns (payload, sender) or None when nobody answers."""
    global packet
    packet = packet % 0xFFFF + 1
    sock.sendto(b"CPNP" + struct.pack(">BBHHHI", 1, command, 0, packet, 0, len(payload)) + payload, (address, PORT))
    end = time.monotonic() + wait
    while (left := end - time.monotonic()) > 0:
        sock.settimeout(left)
        try:
            data, sender = sock.recvfrom(4096)
        except OSError:
            return None
        if len(data) >= 16 and data[:4] == b"CPNP" and data[4] == 0x81 and data[5] == command \
                and struct.unpack(">H", data[8:10])[0] == packet:
            return data[16:], sender[0]
    return None


def cpnp(sock, ip):
    try:
        answer = ask(sock, ip, 0x20)
    except OSError as problem:
        return f"cannot send ({problem})", b""
    if not answer:
        return "NO ANSWER", b""
    b = answer[0]
    if len(b) < 72:
        return f"short answer: {b.hex()}", b
    error = struct.unpack("<I", b[68:72])[0]
    battery = "" if b[67] == 255 else f" {b[67]}/4"
    return (f"{STATE.get(b[0], b[0])}, {ERROR.get(error, hex(error))}, paper {PAPER.get(b[2], b[2])}, "
            f"ink {PAPER.get(b[3], b[3])}, power {POWER.get(b[66], b[66])}{battery}"), b


def run(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=4,
                              env={**os.environ, "LC_ALL": "C", "LANG": "C"}).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def ipp(ip):
    out = run("ipptool", "-tv", "-T", "3", f"ipp://{ip}/ipp/print", "get-printer-attributes.test")
    found = re.findall(r"^\s+(printer-state|printer-state-reasons|media-ready) \([^)]*\) = (.*)$", out, re.M)
    return ", ".join(f"{k.replace('printer-', '')} {v}" for k, v in found) or "NO ANSWER"


def mac():
    out = run("lpstat", "-l", "-p")
    lines = [l.strip() for l in out.splitlines() if re.match(r"printer |\s+Alerts:|\t\S", l)]
    return " | ".join(l for l in lines if re.search(r"^printer .*(selphy|canon)|^Alerts:", l, re.I)) or "nothing"


def main():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    if len(sys.argv) > 1:
        ip = sys.argv[1]
    else:
        try:
            answer = ask(sock, "255.255.255.255", 0x30, bytes(4), 3)
        except OSError:
            answer = None
        if not answer:
            sys.exit("No printer found: run it again with the printer's IP address.")
        ip = answer[1]
    folder = os.path.expanduser("~/Desktop")
    path = os.path.join(folder if os.path.isdir(folder) else ".", "stato_selphy.log")
    print(f"Printer {ip}. Now print a photo from the app; Ctrl-C when it has come out.\nLog: {path}\n")
    last, raw_last = {}, b""
    with open(path, "a") as log:
        log.write(f"--- {time.ctime()}\n")
        try:
            while True:
                text, raw = cpnp(sock, ip)
                for name, value in (("CPNP", text), ("IPP", ipp(ip)), ("MAC", mac())):
                    if last.get(name) != value:
                        last[name] = value
                        line = f"{time.strftime('%H:%M:%S')}  {name:4}  {value}"
                        print(line, flush=True)
                        log.write(line + "\n")
                # Bytes that change but have no known meaning: the pass being printed may be there.
                if raw and raw_last and len(raw) == len(raw_last):
                    changed = [f"{i}:{a:02x}>{b:02x}" for i, (a, b) in enumerate(zip(raw_last, raw)) if a != b]
                    if changed:
                        log.write(f"{time.strftime('%H:%M:%S')}  bytes {' '.join(changed)}\n")
                raw_last = raw or raw_last
                log.flush()
                time.sleep(1)
        except KeyboardInterrupt:
            print(f"\nDone. Log: {path}")


main()
