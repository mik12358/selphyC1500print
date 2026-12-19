#!/usr/bin/env python3
"""The small PhotoPrism library the live tests of the PhotoPrism client expect.

  photoprism-fixtures.py files <originals folder>      12 dated JPEGs and one HEIC (needs Pillow, pillow-heif)
  photoprism-fixtures.py albums <server> <app password> after indexing: the albums "250601 - Viaggio"
                                                        (the 6 oldest JPEGs), "250704 - iPhone" (the HEIC and
                                                        the newest JPEG) and "Vuoto" (empty)
"""
import json
import sys
import urllib.request
from pathlib import Path


def make_files(folder: Path) -> None:
    from PIL import Image, ImageDraw
    import pillow_heif
    pillow_heif.register_heif_opener()
    (folder / "2025" / "trip").mkdir(parents=True, exist_ok=True)
    for i in range(12):
        size = (1600, 1200) if i % 3 else (800, 1200)
        image = Image.new("RGB", size, (40 + 17 * i, 90, 200 - 11 * i))
        ImageDraw.Draw(image).text((50, 50), f"photo {i}", fill=(255, 255, 255))
        when = f"2025:06:{1 + i:02d} {10 + i:02d}:00:00"
        exif = image.getexif()
        exif[306] = when
        exif.get_ifd(0x8769)[0x9003] = when
        image.save(folder / "2025" / "trip" / f"img{i:02d}.jpg", exif=exif, quality=90)
    image = Image.new("RGB", (2000, 1500), (30, 120, 200))
    exif = image.getexif()
    exif[306] = "2025:07:04 12:00:00"
    image.save(folder / "2025" / "iphone.heic", exif=exif)


def call(server: str, password: str, method: str, path: str, body=None):
    request = urllib.request.Request(server.rstrip("/") + "/api/v1/" + path, method=method,
                                     data=None if body is None else json.dumps(body).encode(),
                                     headers={"Authorization": f"Bearer {password}", "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)


def make_albums(server: str, password: str) -> None:
    photos = call(server, password, "GET", "photos?count=100&merged=true&order=oldest")
    jpegs = [p["UID"] for p in photos if not p["FileName"].startswith("2025/iphone")]
    heic = [p["UID"] for p in photos if p["FileName"].startswith("2025/iphone")]
    assert len(jpegs) == 12 and len(heic) == 1, (len(jpegs), len(heic))
    albums = {"250601 - Viaggio": jpegs[:6], "250704 - iPhone": heic + jpegs[-1:], "Vuoto": []}
    for title, members in albums.items():
        uid = call(server, password, "POST", "albums", {"Title": title})["UID"]
        if members:
            call(server, password, "POST", f"albums/{uid}/photos", {"photos": members})
    print("albums:", ", ".join(albums))
    # A title typed in PhotoPrism (as its web page sends it): the app writes it as the caption.
    call(server, password, "PUT", f"photos/{jpegs[0]}", {"Title": "Tramonto al mare", "TitleSrc": "manual"})
    print("title: Tramonto al mare")


if __name__ == "__main__":
    if sys.argv[1:2] == ["files"]:
        make_files(Path(sys.argv[2]))
    elif sys.argv[1:2] == ["albums"]:
        make_albums(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
