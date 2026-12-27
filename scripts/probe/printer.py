#!/usr/bin/env python3
"""TEMPORARY (search for print edge cases): scripts/fake-selphy.py with a behaviour that a file changes while it runs.

    python3 scripts/probe/printer.py <folder> <port> <control.json>

Control: jstate, jreason (the job), pstate, reasons (the printer), notfound (it has forgotten its jobs),
quit (switched off).
"""
import http.server
import importlib.util
import json
import os
import pathlib
import struct
import sys
import threading
import time

here = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("fake", here / "fake-selphy.py")
fake = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fake)
control_file = pathlib.Path(sys.argv[3])


def control():
    try:
        return json.loads(control_file.read_text())
    except (OSError, ValueError):
        return {}


plain = fake.attribute


def attribute(tag, name, *values):
    now = control()
    if name == "printer-state-reasons":
        values = now.get("reasons", ["none"])
    if name == "printer-state":
        values = [now.get("pstate", 3)]
    return plain(tag, name, *values)


class Printer(fake.Printer):
    def job(self, number):
        now = control()
        return b"\x02" + plain(fake.INTEGER, "job-id", number) + plain(fake.URI, "job-uri", f"ipp://127.0.0.1:{sys.argv[2]}/ipp/print/{number}") \
            + plain(fake.ENUM, "job-state", now.get("jstate", 9)) + plain(fake.KEYWORD, "job-state-reasons", now.get("jreason", "none"))

    def body(self):
        data = super().body()
        self.operation, = struct.unpack_from(">H", data, 2)
        return data

    def end_headers(self):
        super().end_headers()
        if getattr(self, "operation", 0) == 9 and control().get("notfound"):
            real, printer = self.wfile, self

            class Once:
                def write(self, data):
                    printer.wfile = real
                    real.write(data[:2] + struct.pack(">H", 0x0406) + data[4:])
            self.wfile = Once()


def watch():
    while True:
        if control().get("quit"):
            os._exit(0)
        time.sleep(0.2)


if control().get("quit"):
    sys.exit(0)
fake.attribute = attribute
fake.Printer.folder = pathlib.Path(sys.argv[1])
fake.Printer.folder.mkdir(parents=True, exist_ok=True)
fake.Printer.documents = len(list(fake.Printer.folder.glob("*.json")))
threading.Thread(target=watch, daemon=True).start()
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[2])), Printer).serve_forever()
