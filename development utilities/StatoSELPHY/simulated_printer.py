"""A stand-in for the SELPHY's CPNP on 127.0.0.1.

UDP 8609: identity, network, status (idle, busy, out of paper, silent, idle), session start and end.
TCP: write size, session status, print commands; takes data in uneven parts and asks for the picture in
three ranges. Prints one line per event; the sheet received is saved as argv[1].
"""
import socket, struct, sys, threading, time

TCP_PORT, SESSION = 8610, 77
start = None
opened = threading.Event()


def packet(command, request, payload, result=0, session=SESSION):
    return b"CPNP\x81" + bytes([command]) + struct.pack(">H", result) + request[8:10] + struct.pack(">HI", session, len(payload)) + payload


def say(text):
    print(text, flush=True)


def exactly(c, n):
    data = b""
    while len(data) < n:
        part = c.recv(n - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def session(c):
    stage, commands, jpeg, sheet, writes, reads = "ready", b"", b"", None, 0, 0
    while True:
        head = exactly(c, 16)
        body = exactly(c, struct.unpack(">I", head[12:])[0])
        assert head[:4] == b"CPNP" and struct.unpack(">H", head[10:12])[0] == SESSION, head
        command = head[5]
        if command == 0x52:
            assert body == b"\0\0\x84\0"
            c.sendall(packet(command, head, b"\0" * 4))
        elif command == 0x51:
            c.sendall(packet(command, head, struct.pack(">I", 33792)))
        elif command == 0x20:
            reads += 1
            status = bytearray(64)
            status[2] = 1
            request = offset = length = 0
            if reads == 1:
                status[8] = 0x0F
            elif stage == "ready":
                request = 0x10000 if reads > 3 else 0
            elif len(jpeg) < sheet:
                request, offset = 0x20000, len(jpeg)
                length = min(sheet // 3 + 1, sheet - offset)
            else:
                request = 0x70000
            status[16:32] = struct.pack("<IIII", request, 0, offset, length)
            c.sendall(packet(command, head, bytes(status)))
        elif command == 0x21:
            writes += 1
            taken = 0 if writes == 3 else (len(body) if writes % 4 else max(1, len(body) // 3))
            commands += body[:taken]
            c.sendall(packet(command, head, struct.pack(">I", taken)))
            while len(commands) >= 8 and len(commands) >= (size := struct.unpack("<I", commands[4:8])[0]):
                one, commands = commands[:size], commands[size:]
                code = one[2]
                if code == 7:
                    assert size == 192
                    sheet = struct.unpack("<I", one[32:36])[0]
                    stage = "data"
                    say(f"StartSpool paper={one[14]} optimize={one[17]} border={one[18]} finish={one[19]} jpeg={sheet}")
                elif code == 1:
                    total, width, height = struct.unpack("<III", one[20:32])
                    offset, length = struct.unpack("<II", one[96:104])
                    assert total == sheet and offset == len(jpeg) and length == size - 104, (total, offset, length, size)
                    jpeg += one[104:]
                    if len(jpeg) == sheet:
                        open(sys.argv[1], "wb").write(jpeg)
                        say(f"picture complete {width}x{height}")
                else:
                    say(f"command {code}")


def tcp():
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", TCP_PORT))
    s.listen()
    while True:
        c, _ = s.accept()
        try:
            session(c)
        except EOFError:
            say("TCP closed")


threading.Thread(target=tcp, daemon=True).start()
u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
u.bind(("127.0.0.1", 8609))
while True:
    request, sender = u.recvfrom(999)
    command, payload = request[5], request[16:]
    assert request[:4] == b"CPNP" and struct.unpack(">I", request[12:16])[0] == len(payload), request
    if command == 0x30:
        u.sendto(packet(command, request, b"\0\x30MFG:Canon;MDL:SELPHY CP1500;"), sender)
    elif command == 0x01:
        u.sendto(packet(command, request, bytes(6) + bytes([2, 0, 0, 0, 0, 1, 127, 0, 0, 1])), sender)
    elif command == 0x10:
        assert len(payload) == 392 and payload[72:88].decode("utf-16-be") == "SPL v2.0"
        busy = opened.is_set()
        opened.set()
        say("session refused" if busy else "session start")
        u.sendto(packet(command, request, bytes(4) + struct.pack(">H", TCP_PORT), 0x8501 if busy else 0), sender)
    elif command == 0x11:
        opened.clear()
        say("session end")
        u.sendto(packet(command, request, b""), sender)
    elif command == 0x20:
        start = start or time.time()
        elapsed = time.time() - start
        if 8 < elapsed < 11:
            continue
        status = bytearray(512)
        status[2] = status[3] = 4
        status[67] = 255
        status[80:84] = b"1070"
        status[132:140] = struct.pack("<HHHH", 64, 64, 8000, 8000)
        status[0] = 1 if elapsed < 3 or elapsed > 11 else 2
        if 6 < elapsed < 8:
            status[0] = 241
            status[68:72] = struct.pack("<I", 0x10101)
        u.sendto(packet(command, request, bytes(status), session=0), sender)
