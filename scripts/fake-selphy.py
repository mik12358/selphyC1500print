#!/usr/bin/env python3
"""A stand-in for the SELPHY CP1500 on the network, for the tests of the print path (standard library only).

It answers the IPP requests of macOS's print system as the printer does (the attributes of a CP1500 with
firmware 1.0.7.0), prints nothing, and keeps what it receives in a folder, one pair of files per document:
`<n>.json` (the attributes of the job, as sent) and `<n>.bin` (the document, byte for byte).

    python3 scripts/fake-selphy.py <folder> [port]

A job whose title starts with "cancelled" or "stopped" ends as if it had been cancelled, or stopped, on the
printer; of those with the same title starting with "first only", all but the first are cancelled; one that starts
with "forgotten" is missing from the printer's list of jobs, as after it was
switched off.

then set up a queue with the SELPHY's PPD (Tests/Fixtures) on ipp://127.0.0.1:<port>/ipp/print.
"""
import http.server
import json
import pathlib
import struct
import sys
import threading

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
    documents = 0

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

    def job(self, number):
        title = self.title(number)
        again = title.startswith("first only") and any(self.title(earlier) == title for earlier in Printer.jobs if earlier < number)
        state, reason = (7, "job-canceled-by-user") if title.startswith("cancelled") or again else \
            (8, "aborted-by-system") if title.startswith("stopped") else (9, "job-completed-successfully")
        uri = f"ipp://{self.headers.get('Host', 'localhost')}/ipp/print/{number}"
        return b"\x02" + b"".join([
            attribute(INTEGER, "job-id", number), attribute(URI, "job-uri", uri),
            attribute(NAME, "job-name", title),
            attribute(ENUM, "job-state", state), attribute(KEYWORD, "job-state-reasons", reason),
            attribute(INTEGER, "job-impressions-completed", 1), attribute(INTEGER, "job-media-sheets-completed", 1)])

    def do_POST(self):
        data = self.body()
        operation, request = struct.unpack_from(">Hi", data, 2)
        groups, start = parse(data)
        answer = b""
        with Printer.lock:
            if operation in (2, 5):     # Print-Job, Create-Job
                number = len(Printer.jobs) + 1
                Printer.jobs[number] = groups
                answer = self.job(number)
            elif operation in (6, 8, 9):  # Send-Document, Cancel-Job, Get-Job-Attributes
                number = groups["operation"].get("job-id", len(Printer.jobs))
                answer = self.job(number)
            elif operation == 10:       # Get-Jobs
                answer = b"".join(self.job(number) for number in sorted(Printer.jobs, reverse=True)
                                  if not self.title(number).startswith("forgotten"))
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
        response = data[:2] + b"\x00\x00" + struct.pack(">i", request) + b"\x01" \
            + attribute(CHARSET, "attributes-charset", "utf-8") + attribute(LANGUAGE, "attributes-natural-language", "en-us") + answer + b"\x03"
        self.send_response(200)
        self.send_header("Content-Type", "application/ipp")
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)

    def log_message(self, format, *arguments):
        pass


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    Printer.folder = pathlib.Path(sys.argv[1])
    Printer.folder.mkdir(parents=True, exist_ok=True)
    port = int(sys.argv[2]) if len(sys.argv) > 2 else 8632
    http.server.ThreadingHTTPServer(("127.0.0.1", port), Printer).serve_forever()
