#!/usr/bin/env python3
"""A stand-in for the SELPHY CP1500 on the network, for the tests of the print path (standard library only).

It answers the IPP requests of macOS's print system as the printer does (the attributes of a CP1500 with
firmware 1.0.7.0), prints nothing, and keeps what it receives in a folder, one pair of files per document:
`<n>.json` (the attributes of the job, as sent) and `<n>.bin` (the document, byte for byte).

    python3 scripts/fake-selphy.py <folder> [port] [address]

A job whose title starts with "cancelled" or "stopped" ends as if it had been cancelled, or stopped, on the
printer; of those with the same title starting with "first only", all but the first are cancelled; one that starts
with "forgotten" is missing from the printer's list of jobs, as after it was
switched off. Anywhere in a title:

- "slow": the sheet takes 8 seconds to print;
- "late list": the job is in the printer's list only 4 seconds after it has ended;
- "old namesake": the job is not in the list, but one with the same title cancelled an hour ago is;
- "network gap": 3 seconds in, the printer cannot be reached for 20 seconds, and prints on (25 seconds);
- "power cut": 3 seconds in, the printer goes off for 25 seconds and forgets its jobs.

With an address of its own (127.0.0.2) it also answers Canon's CPNP on UDP port 8609, as the printer does: Image
Optimize is on if the folder holds a file "image-optimize". The paths /ipp/silent, /ipp/broken, /ipp/garbage,
/ipp/refused, /ipp/empty, /ipp/untimed, /ipp/old and /ipp/recent answer every question the same odd way.

then set up a queue with the SELPHY's PPD (Tests/Fixtures) on ipp://127.0.0.1:<port>/ipp/print.
"""
import http.server
import json
import pathlib
import socket
import struct
import sys
import threading
import time

INTEGER, BOOLEAN, ENUM, RESOLUTION, RANGE = 0x21, 0x22, 0x23, 0x32, 0x33
COLLECTION, END_COLLECTION, MEMBER = 0x34, 0x37, 0x4A
TEXT, NAME, KEYWORD, URI, CHARSET, LANGUAGE, MIME = 0x41, 0x42, 0x44, 0x45, 0x47, 0x48, 0x49


def attribute(tag, name, *values):
    out = b""
    for index, value in enumerate(values):
        key = name.encode() if index == 0 else b""
        if tag == COLLECTION:
            out += struct.pack(">BH", tag, len(key)) + key + struct.pack(">H", 0)
            for member, member_tag, member_value in value:
                out += struct.pack(">BHH", MEMBER, 0, len(member)) + member.encode()
                out += attribute(member_tag, "", member_value)
            out += struct.pack(">BHH", END_COLLECTION, 0, 0)
            continue
        if tag in (INTEGER, ENUM):
            data = struct.pack(">i", value)
        elif tag == BOOLEAN:
            data = bytes([value])
        elif tag == RESOLUTION:
            data = struct.pack(">iib", value, value, 3)
        elif tag == RANGE:
            data = struct.pack(">ii", *value)
        else:
            data = value.encode()
        out += struct.pack(">BH", tag, len(key)) + key + struct.pack(">H", len(data)) + data
    return out


def media(width, height, sides, ends):
    return [("media-size", COLLECTION, [("x-dimension", INTEGER, width), ("y-dimension", INTEGER, height)]),
            ("media-bottom-margin", INTEGER, ends), ("media-left-margin", INTEGER, sides),
            ("media-right-margin", INTEGER, sides), ("media-top-margin", INTEGER, ends),
            ("media-type", KEYWORD, "photographic"), ("media-source", KEYWORD, "photo")]


POSTCARD = media(10000, 14800, 250, 370), media(10000, 14800, 0, 0)
PAPERS = POSTCARD + (media(8900, 11900, 250, 340), media(8900, 11900, 0, 0), media(5400, 8600, 250, 640), media(5400, 8600, 0, 0))


def printer_attributes(uri):
    return b"".join([
        attribute(KEYWORD, "compression-supported", "none"),
        attribute(INTEGER, "copies-default", 1),
        attribute(RANGE, "copies-supported", (1, 99)),
        attribute(MIME, "document-format-default", "image/urf"),
        attribute(MIME, "document-format-supported", "image/urf", "application/octet-stream", "image/jpeg", "image/pwg-raster"),
        attribute(KEYWORD, "media-default", "jpn_hagaki_100x148mm"),
        attribute(KEYWORD, "media-supported", "jpn_hagaki_100x148mm", "om_dsc-photo_89x119mm", "om_card_54x86mm",
                  "custom_min_53x85mm", "custom_max_102x153mm"),
        attribute(COLLECTION, "media-col-default", POSTCARD[0]),
        attribute(KEYWORD, "media-col-supported", "media-size", "media-bottom-margin", "media-left-margin", "media-right-margin",
                  "media-top-margin", "media-type", "media-source"),
        attribute(COLLECTION, "media-col-database", *PAPERS),
        attribute(COLLECTION, "media-col-ready", *POSTCARD),
        attribute(KEYWORD, "media-type-supported", "photographic"),
        attribute(RESOLUTION, "printer-resolution-default", 300),
        attribute(RESOLUTION, "printer-resolution-supported", 300),
        attribute(ENUM, "print-quality-default", 4),
        attribute(ENUM, "print-quality-supported", 4),
        attribute(KEYWORD, "print-scaling-default", "auto"),
        attribute(KEYWORD, "print-scaling-supported", "auto", "auto-fit", "fill", "fit", "none"),
        attribute(KEYWORD, "print-color-mode-default", "color"),
        attribute(KEYWORD, "print-color-mode-supported", "auto", "color", "monochrome", "auto-monochrome"),
        attribute(KEYWORD, "sides-supported", "one-sided"),
        attribute(URI, "printer-uri-supported", uri),
        attribute(KEYWORD, "uri-authentication-supported", "none"),
        attribute(KEYWORD, "uri-security-supported", "none"),
        attribute(NAME, "printer-name", "Canon SELPHY CP1500"),
        attribute(TEXT, "printer-make-and-model", "Canon SELPHY CP1500 HTTP"),
        attribute(ENUM, "printer-state", 3),
        attribute(KEYWORD, "printer-state-reasons", "none"),
        attribute(KEYWORD, "ipp-versions-supported", "1.1", "2.0"),
        attribute(ENUM, "operations-supported", 2, 4, 5, 6, 8, 9, 10, 11, 0x3C),
        attribute(BOOLEAN, "multiple-document-jobs-supported", False),
        attribute(CHARSET, "charset-configured", "utf-8"),
        attribute(CHARSET, "charset-supported", "utf-8", "us-ascii"),
        attribute(LANGUAGE, "natural-language-configured", "en-us"),
        attribute(LANGUAGE, "generated-natural-language-supported", "en-us"),
        attribute(BOOLEAN, "printer-is-accepting-jobs", True),
        attribute(INTEGER, "queued-job-count", 0),
        attribute(BOOLEAN, "color-supported", True),
        attribute(KEYWORD, "pdl-override-supported", "attempted"),
        attribute(INTEGER, "printer-up-time", 412),
        attribute(KEYWORD, "job-creation-attributes-supported", "copies", "finishings", "job-name", "media", "media-col",
                  "orientation-requested", "output-bin", "print-color-mode", "print-quality", "printer-resolution", "sides",
                  "ipp-attribute-fidelity"),
        attribute(KEYWORD, "urf-supported", "W8", "SRGB24", "V1.5", "RS300", "IS7", "MT11", "PQ4", "OB9", "IFU0", "OFU0", "CP99"),
        attribute(KEYWORD, "ipp-features-supported", "airprint-1.4"),
    ])


def parse(data):
    """The groups of an IPP request ({name: value or list}) and where the document starts."""
    position = 8
    groups = {}
    group = None

    def item():
        nonlocal position
        tag, length = struct.unpack_from(">BH", data, position)
        name = data[position + 3:position + 3 + length].decode()
        position += 3 + length
        length, = struct.unpack_from(">H", data, position)
        raw = data[position + 2:position + 2 + length]
        position += 2 + length
        if tag == COLLECTION:
            members, member = {}, None
            while True:
                inner_tag, _, value = item()
                if inner_tag == END_COLLECTION:
                    return tag, name, members
                if inner_tag == MEMBER:
                    member = value
                else:
                    members[member] = value
        if tag in (INTEGER, ENUM):
            return tag, name, struct.unpack(">i", raw)[0]
        if tag == BOOLEAN:
            return tag, name, bool(raw[0])
        if tag in (RESOLUTION, RANGE):
            return tag, name, list(struct.unpack(">iib" if tag == RESOLUTION else ">ii", raw))
        return tag, name, raw.decode("utf-8", "replace")

    last = None
    while True:
        tag = data[position]
        if tag == 3:
            return groups, position + 1
        if tag < 0x10:
            group = groups.setdefault({1: "operation", 2: "job", 4: "printer"}.get(tag, str(tag)), {})
            position += 1
            continue
        _, name, value = item()
        if name:
            last = name
            group[name] = value
        else:
            group[last] = (group[last] if isinstance(group[last], list) else [group[last]]) + [value]


class Printer(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    folder = pathlib.Path(".")
    lock = threading.Lock()
    jobs = {}
    started = {}
    interrupted = set()
    number = 0
    documents = 0
    server = None
    away = 0
    switched_on = time.monotonic() - 100000

    def body(self):
        if self.headers.get("Expect", "").lower() == "100-continue":
            self.send_response_only(100)
            self.end_headers()
        if "chunked" not in self.headers.get("Transfer-Encoding", "").lower():
            return self.rfile.read(int(self.headers.get("Content-Length", 0)))
        data = b""
        while size := int(self.rfile.readline().split(b";")[0], 16):
            data += self.rfile.read(size)
            self.rfile.readline()
        self.rfile.readline()
        return data

    @staticmethod
    def title(number):
        return Printer.jobs.get(number, {}).get("operation", {}).get("job-name", "")

    @staticmethod
    def ended(number):
        """When the job is, or will be, finished."""
        title = Printer.title(number)
        lasts = 25 if "network gap" in title or "power cut" in title else 8 if "slow" in title else 0
        return Printer.started.get(number, 0) + lasts

    @staticmethod
    def listed(number):
        title = Printer.title(number)
        return not title.startswith("forgotten") and "old namesake" not in title \
            and time.monotonic() >= Printer.ended(number) + (4 if "late list" in title else 0)

    @staticmethod
    def times(ago):
        up = int(time.monotonic() - Printer.switched_on)
        return attribute(INTEGER, "time-at-completed", up - ago) + attribute(INTEGER, "job-printer-up-time", up)

    @staticmethod
    def leave(seconds, forget):
        """The printer goes off, or out of reach: nobody listens until it is back."""
        with Printer.lock:
            Printer.away = seconds
            if forget:
                Printer.jobs.clear()
                Printer.switched_on = time.monotonic() + seconds
        Printer.server.shutdown()

    def job(self, number):
        title = self.title(number)
        again = title.startswith("first only") and any(self.title(earlier) == title for earlier in Printer.jobs if earlier < number)
        state, reason = (7, "job-canceled-by-user") if title.startswith("cancelled") or again else \
            (8, "aborted-by-system") if title.startswith("stopped") else (9, "job-completed-successfully")
        left = self.ended(number) - time.monotonic()
        if left > 0:
            state, reason = 5, "job-printing"
        uri = f"ipp://{self.headers.get('Host', 'localhost')}/ipp/print/{number}"
        return b"\x02" + b"".join([
            attribute(INTEGER, "job-id", number), attribute(URI, "job-uri", uri),
            attribute(NAME, "job-name", title),
            attribute(ENUM, "job-state", state), attribute(KEYWORD, "job-state-reasons", reason),
            attribute(INTEGER, "job-impressions-completed", 1), attribute(INTEGER, "job-media-sheets-completed", 1),
            self.times(int(-left)) if left <= 0 else b""])

    @staticmethod
    def namesake(title, number, times=b""):
        return b"\x02" + attribute(INTEGER, "job-id", number) + attribute(NAME, "job-name", title) + attribute(ENUM, "job-state", 7) + times

    def odd(self, kind):
        """The answers no test should hang or be misled by; None: nothing is said at all."""
        if kind == "silent":
            time.sleep(30)
            return None
        if kind == "broken":
            return None
        if kind == "garbage":
            return b"<html>not a printer</html>"
        head, end = b"\x02\x00%s\x00\x00\x00\x01\x01" % (b"\x05\x01" if kind == "refused" else b"\x00\x00"), b"\x03"
        head += attribute(CHARSET, "attributes-charset", "utf-8") + attribute(LANGUAGE, "attributes-natural-language", "en-us")
        return head + {"untimed": self.namesake("sheet", 7), "old": self.namesake("sheet", 7, self.times(3600)),
                       "recent": self.namesake("sheet", 7, self.times(1))}.get(kind, b"") + end

    def do_POST(self):
        data = self.body()
        if Printer.away:
            self.close_connection = True
            return
        kind = self.path.rsplit("/", 1)[-1]
        if kind in ("silent", "broken", "garbage", "refused", "empty", "untimed", "old", "recent"):
            answer = self.odd(kind)
            self.close_connection = True
            if answer is not None:
                self.send_response(200)
                self.send_header("Content-Type", "application/ipp")
                self.send_header("Content-Length", str(len(answer)))
                self.end_headers()
                self.wfile.write(answer)
            return
        status = b"\x00\x00"
        operation, request = struct.unpack_from(">Hi", data, 2)
        groups, start = parse(data)
        answer = b""
        with Printer.lock:
            if operation in (2, 5):     # Print-Job, Create-Job
                Printer.number += 1
                number = Printer.number
                Printer.jobs[number] = groups
                Printer.started[number] = time.monotonic()
                answer = self.job(number)
            elif operation in (6, 8, 9):  # Send-Document, Cancel-Job, Get-Job-Attributes
                number = groups["operation"].get("job-id", Printer.number)
                answer = self.job(number) if number in Printer.jobs else b""
                if not answer:
                    status = b"\x04\x06"     # client-error-not-found
            elif operation == 10:       # Get-Jobs
                answer = b"".join(self.job(number) for number in sorted(Printer.jobs, reverse=True)
                                  if self.listed(number))
                answer += b"".join(self.namesake(self.title(number), number - 1, self.times(3600)) for number in Printer.jobs
                                   if "old namesake" in self.title(number))
            elif operation == 11:       # Get-Printer-Attributes
                answer = b"\x04" + printer_attributes(f"ipp://{self.headers.get('Host', 'localhost')}/ipp/print")
            if operation in (2, 6) and len(data) > start:
                Printer.documents += 1
                kept = {"job": Printer.jobs.get(number, {}), "document": groups, "length": len(data) - start}
                (Printer.folder / f"{Printer.documents}.bin").write_bytes(data[start:])
                # Written last, under its name at once: a reader that sees it finds the document complete.
                draft = Printer.folder / f"{Printer.documents}.tmp"
                draft.write_text(json.dumps(kept, indent=1))
                draft.rename(Printer.folder / f"{Printer.documents}.json")
                # From the document on, however long it took to arrive.
                Printer.started[number] = time.monotonic()
                title = self.title(number)
                if ("network gap" in title or "power cut" in title) and title not in Printer.interrupted:
                    Printer.interrupted.add(title)
                    leave = threading.Timer(3, Printer.leave, (25, True) if "power cut" in title else (20, False))
                    leave.daemon = True
                    leave.start()
        response = data[:2] + status + struct.pack(">i", request) + b"\x01" \
            + attribute(CHARSET, "attributes-charset", "utf-8") + attribute(LANGUAGE, "attributes-natural-language", "en-us") + answer + b"\x03"
        self.send_response(200)
        self.send_header("Content-Type", "application/ipp")
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)

    def log_message(self, format, *arguments):
        pass


def answer_cpnp(address):
    """Canon's status, as far as the app reads it: the print finish (satin), Image Optimize, the cassettes (the paper one
    is out while "paper-out" is in the folder) and the error whose code, as in 0x10101, is in the file "cpnp-error"."""
    questions = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    questions.bind((address, 8609))
    while True:
        question, sender = questions.recvfrom(256)
        if Printer.away or len(question) != 16 or question[:4] != b"CPNP":
            continue
        state = bytearray(512)
        state[0], state[2], state[3] = 1, 1 if (Printer.folder / "paper-out").exists() else 4, 4
        try:
            code = int((Printer.folder / "cpnp-error").read_text(), 0)
            state[0] = 241
            state[68:72] = struct.pack("<I", code)
        except (OSError, ValueError):
            pass
        state[43] = 4
        state[44] = 2 if (Printer.folder / "image-optimize").exists() else 1
        questions.sendto(b"CPNP\x81\x20\x00\x00" + question[8:10] + b"\x00\x00" + struct.pack(">I", len(state)) + state, sender)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    Printer.folder = pathlib.Path(sys.argv[1])
    Printer.folder.mkdir(parents=True, exist_ok=True)
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 8632
    address = sys.argv[3] if len(sys.argv) > 3 else "127.0.0.1"
    if len(sys.argv) > 3:
        threading.Thread(target=answer_cpnp, args=(address,), daemon=True).start()
    while True:
        Printer.server = http.server.ThreadingHTTPServer((address, port), Printer)
        Printer.server.serve_forever()
        Printer.server.server_close()
        time.sleep(Printer.away)
        Printer.away = 0
