"""Acquire the public MIT-licensed artist sources for an offline rebuild."""

import hashlib
import sys
import urllib.request
from pathlib import Path

REVISION = "0943055db6ec570bcef9f2c8b41c9e5467c808f9"
BASE = f"https://raw.githubusercontent.com/microsoft/Microsoft-Rocketbox/{REVISION}/"
ATHLETE = "Assets/Avatars/Professions/Sports_Male_04/"
INPUTS = {
    "LICENSE.md": "17474e386e0b9e1a700cc3d06b2b0882a2c376d9c6b49c7f8274409b8f8d2352",
    ATHLETE
    + "Export/Sports_Male_04.fbx": "55489f2b44880684c304be589667d12ebf86d35ee513f2e09ff3fbd9783f9f4c",
    ATHLETE
    + "Textures/m026_body_color.tga": "18450cf17ca22c11dcadac16bb27a546a264b8d17a70721b58e311cd23e7d04c",
    ATHLETE
    + "Textures/m026_body_normal.tga": "72f04c200856cb7f46f131ef6ec50cc0e93e762c422a57eeca0f395bdbb6dcac",
    ATHLETE
    + "Textures/m026_head_color.tga": "2c46317dbf7c1f746b3d13ed51bef2c1e04241896ab6ce44390d17b3c8199d4f",
    ATHLETE
    + "Textures/m026_head_normal.tga": "71813447c4ed2069d68ae1a6a230b0bb7f415b933a8d1c839f1a68fee2d0e7f4",
}


def acquire(directory):
    directory.mkdir(exist_ok=True, parents=True)
    for path, digest in INPUTS.items():
        dest = directory / Path(path).name
        if dest.exists():
            data = dest.read_bytes()
        else:
            with urllib.request.urlopen(BASE + path, timeout=60) as response:
                data = response.read(13_000_000)
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(f"Unexpected source content for {dest.name}")
        if not dest.exists():
            with dest.open("xb") as f:
                f.write(data)
        print(dest.name, "verified")


if __name__ == "__main__":
    acquire(Path(sys.argv[1]))
