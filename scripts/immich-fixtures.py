#!/usr/bin/env python3
"""The small Immich library the live tests of the Immich client expect.

  immich-fixtures.py <server> <work folder>

Signs up the first user of a new, empty Immich, uploads 12 dated JPEGs, a HEIC, a RAW (DNG) and
a JPEG without a date, makes the albums "250601 - Viaggio" (the
6 oldest JPEGs), "250704 - iPhone" (the HEIC and the newest JPEG) and "Vuoto" (empty), describes and
places one photo, crops another (an edit of Immich's), archives a third, and prints an API key with
only the permissions the app asks for (the last line of the output). Needs Pillow, pillow-heif,
numpy and tifffile.
"""
import json
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

EMAIL, PASSWORD = "admin@example.com", "insecure-test-only"
# What the app needs, and nothing that can change the library.
PERMISSIONS = ["album.read", "asset.read", "asset.view", "asset.download"]


def make_files(folder: Path) -> list[Path]:
    import numpy
    import pillow_heif
    import tifffile
    from PIL import Image, ImageDraw
    pillow_heif.register_heif_opener()
    folder.mkdir(parents=True, exist_ok=True)
    files = []
    for i in range(12):
        size = (1600, 1200) if i % 3 else (800, 1200)
        image = Image.new("RGB", size, (40 + 17 * i, 90, 200 - 11 * i))
        ImageDraw.Draw(image).text((50, 50), f"photo {i}", fill=(255, 255, 255))
        when = f"2025:06:{1 + i:02d} {10 + i:02d}:00:00"
        exif = image.getexif()
        exif[306] = when
        exif.get_ifd(0x8769)[0x9003] = when
        if i == 1:
            exif[270] = "OLYMPUS DIGITAL CAMERA"      # a camera's description, not a caption
        files.append(folder / f"img{i:02d}.jpg")
        image.save(files[-1], exif=exif, quality=90)
    image = Image.new("RGB", (2000, 1500), (30, 120, 200))
    exif = image.getexif()
    exif[306] = "2025:07:04 12:00:00"
    exif.get_ifd(0x8769)[0x9003] = "2025:07:04 12:00:00"
    files.append(folder / "iphone.heic")
    image.save(files[-1], exif=exif)
    files.append(folder / "undated.jpg")
    Image.new("RGB", (900, 600), (90, 90, 90)).save(files[-1])
    # A small DNG: a Bayer mosaic with the tags a RAW reader needs.
    height, width = 1200, 1800
    ramp = numpy.linspace(2000, 40000, width, dtype=numpy.uint16)
    mosaic = numpy.broadcast_to(ramp, (height, width)).copy()
    files.append(folder / "raw.dng")
    matrix = [(1, 1), (0, 1), (0, 1), (0, 1), (1, 1), (0, 1), (0, 1), (0, 1), (1, 1)]
    tifffile.imwrite(files[-1], mosaic, photometric=32803, metadata=None, software="fixtures", datetime="2025:06:20 09:00:00", extratags=[
        (33421, 3, 2, (2, 2), True), (33422, 1, 4, bytes([0, 1, 1, 2]), True),            # the RGGB pattern
        (50706, 1, 4, bytes([1, 4, 0, 0]), True), (50708, 2, 0, "SELPHY test camera", True),
        (50721, 10, 9, tuple(n for pair in matrix for n in pair), True),                  # ColorMatrix1
        (50728, 5, 3, (1, 1, 1, 1, 1, 1), True), (50778, 3, 1, 21, True), (50717, 4, 1, 65535, True)])
    return files


class Server:
    def __init__(self, address: str):
        self.root = address.rstrip("/") + "/api/"
        self.token = ""

    def call(self, method: str, path: str, body=None, data=None, kind="application/json"):
        payload = data if data is not None else None if body is None else json.dumps(body).encode()
        headers = {"Accept": "application/json"}
        if payload is not None:
            headers["Content-Type"] = kind
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        request = urllib.request.Request(self.root + path, method=method, data=payload, headers=headers)
        try:
            with urllib.request.urlopen(request, timeout=60) as answer:
                text = answer.read()
        except urllib.error.HTTPError as error:
            sys.exit(f"{method} {path}: {error.code} {error.read().decode(errors='replace')[:500]}")
        return json.loads(text) if text else None

    def upload(self, file: Path) -> str:
        boundary = uuid.uuid4().hex
        when = "2025-01-01T00:00:00.000Z"
        parts = b"".join(f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode()
                         for name, value in [("fileCreatedAt", when), ("fileModifiedAt", when), ("filename", file.name)])
        parts += (f'--{boundary}\r\nContent-Disposition: form-data; name="assetData"; filename="{file.name}"\r\n'
                  "Content-Type: application/octet-stream\r\n\r\n").encode() + file.read_bytes() + f"\r\n--{boundary}--\r\n".encode()
        return self.call("POST", "assets", data=parts, kind=f"multipart/form-data; boundary={boundary}")["id"]

    def assets(self) -> dict:
        items = self.call("POST", "search/metadata", {"size": 1000, "withExif": True})["assets"]["items"]
        return {item["originalFileName"]: item for item in items}

    def wait(self, what: str, ready) -> None:
        for _ in range(120):
            if ready():
                return
            time.sleep(1)
        sys.exit(f"Immich did not finish: {what}")


def main(address: str, folder: Path) -> None:
    files = make_files(folder)
    server = Server(address)
    server.call("POST", "auth/admin-sign-up", {"email": EMAIL, "password": PASSWORD, "name": "Test"})
    server.token = server.call("POST", "auth/login", {"email": EMAIL, "password": PASSWORD})["accessToken"]
    ids = {file.name: server.upload(file) for file in files}
    # The metadata and the thumbnails are made in the background.
    server.wait("metadata and thumbnails", lambda: len(found := server.assets()) == len(files)
                and all(a["thumbhash"] and a["width"] for a in found.values()))
    albums = {"250601 - Viaggio": [ids[f"img{i:02d}.jpg"] for i in range(6)],
              "250704 - iPhone": [ids["iphone.heic"], ids["img11.jpg"]], "Vuoto": []}
    for title, members in albums.items():
        server.call("POST", "albums", {"albumName": title, "assetIds": members})
    server.call("PUT", f"assets/{ids['img00.jpg']}", {"description": "Tramonto al mare\nCon i nonni", "latitude": 41.8931, "longitude": 12.4828})
    server.call("PUT", f"assets/{ids['img02.jpg']}/edits", {"edits": [{"action": "crop", "parameters": {"x": 100, "y": 100, "width": 1200, "height": 800}}]})
    server.call("PUT", "assets", {"ids": [ids["img03.jpg"]], "visibility": "archive"})
    server.wait("the edit and the place", lambda: (found := server.assets())["img02.jpg"]["width"] == 1200 and found["img02.jpg"]["isEdited"]
                and (found["img00.jpg"]["exifInfo"].get("country") or ""))
    print("albums:", ", ".join(albums))
    key = server.call("POST", "api-keys", {"name": "SELPHY", "permissions": PERMISSIONS})
    print(key["secret"])


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], Path(sys.argv[2]))
