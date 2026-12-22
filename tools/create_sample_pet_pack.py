"""Create an original, CC0 Dragonbone sample character with only Python stdlib."""

import argparse
import json
from pathlib import Path
import struct
import zipfile
import zlib
from xml.etree.ElementTree import Element, SubElement, tostring


def sprite(pose, phase, padding=0):
    width = height = 96 + padding * 2
    pixels = bytearray(width * height * 4)

    def ellipse(cx, cy, rx, ry, color):
        cx += padding
        cy += padding
        for y in range(max(0, int(cy - ry)), min(height, int(cy + ry) + 1)):
            for x in range(max(0, int(cx - rx)), min(width, int(cx + rx) + 1)):
                if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1:
                    start = (y * width + x) * 4
                    pixels[start:start + 4] = bytes(color)

    green = (82, 145, 121, 255)
    cream = (245, 235, 202, 255)
    dark = (31, 64, 60, 255)
    bob = (phase % 2) * 2
    if pose in ("fly", "jump", "fall"):
        ellipse(20, 46 - phase * 2, 16, 7, cream)
        ellipse(76, 46 - phase * 2, 16, 7, cream)
    ellipse(29, 24 + bob, 7, 15, green)
    ellipse(65, 24 + bob, 7, 15, green)
    ellipse(48, 53 + bob, 29, 31, green)
    ellipse(48, 67 + bob, 18, 14, cream)
    step = 5 if pose == "walk" and phase % 2 else 0
    if pose == "climb":
        ellipse(22, 38 + phase * 3, 7, 5, green)
        ellipse(74, 48 - phase * 3, 7, 5, green)
    ellipse(32 - step, 83, 10, 5, green)
    ellipse(64 + step, 83, 10, 5, green)
    for x in (37, 59):
        ellipse(x, 47 + bob, 3, 1 if phase == 3 else 4, dark)
    ellipse(48, 58 + bob, 4, 2, dark)
    if pose in ("pet", "feed", "play"):
        ellipse(29, 57 + bob, 4, 3, (235, 165, 156, 255))
        ellipse(67, 57 + bob, 4, 3, (235, 165, 156, 255))
    if pose == "feed":
        ellipse(49, 69, 6, 6, (230, 179, 85, 255))

    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff))

    rows = b"".join(b"\x00" + pixels[y * width * 4:(y + 1) * width * 4]
                    for y in range(height))
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def create(destination, shimeji=False):
    manifest = {
        "formatVersion": 1,
        "name": "小芽龙 · 示例角色",
        "author": "Dragonbone project — original procedural artwork",
        "license": "CC0-1.0: original sample artwork dedicated to the public domain.",
        "animations": {},
    }
    images = {}
    poses = ("idle", "walk", "jump", "fall", "climb", "fly", "drag", "pet", "feed", "play")
    for pose in poses:
        manifest["animations"][pose] = []
        for phase in range(4):
            name = f"frames/{pose}_{phase}.png"
            images[name] = sprite(pose, phase)
            manifest["animations"][pose].append({"file": name, "durationMs": 160})
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        raise SystemExit(f"Refusing to overwrite existing file: {destination}")
    with zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED) as archive:
        if shimeji:
            root = Element("Shimeji", xmlns="http://www.group-finity.com/Mascot")
            actions = SubElement(root, "ActionList")
            names = {"idle": "Stand", "walk": "Walk", "jump": "Jump",
                     "fall": "Fall", "climb": "ClimbWall", "drag": "Dragged",
                     "play": "Play"}
            for pose, name in names.items():
                action = SubElement(actions, "Action", Name=name, Type="Stay")
                animation = SubElement(action, "Animation")
                for phase in range(4):
                    filename = f"{pose}_{phase}.png"
                    padding = phase * 4
                    SubElement(animation, "Pose", Image=f"/{filename}", Duration="10",
                               ImageAnchor=f"{48 + padding},{96 + padding}")
                    archive.writestr(f"img/{filename}", sprite(pose, phase, padding))
            archive.writestr("conf/actions.xml", tostring(root, encoding="utf-8", xml_declaration=True))
            archive.writestr("README.txt", "小芽龙 Shimeji 静态动作示例。原创程序绘制，CC0-1.0。\n"
                             "包含 Stand/Walk/Jump/Fall/ClimbWall/Dragged/Play。\n"
                             "不同帧含不同透明边距，ImageAnchor 保持角色位置一致。\n")
        else:
            archive.writestr("pet.json", json.dumps(manifest, ensure_ascii=False, indent=2))
            for name, image in images.items():
                archive.writestr(name, image)
    print(destination.resolve())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--shimeji", action="store_true", help="Export conf/actions.xml and img/ layout")
    args = parser.parse_args()
    create(args.destination, shimeji=args.shimeji)
