"""Convert verified, local dsh-pet GIF previews into silent Dragonbone frames.

Run with SOURCE_DIR (the pinned preview GIFs) and a new OUTPUT_DIR under
.artifacts/. Requires Pillow with lossless WebP support. No network or upstream
code execution. The output is for local, noncommercial test snapshots only.
"""

import argparse
from dataclasses import dataclass
import hashlib
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image, ImageOps, ImageSequence


REPOSITORY = "https://github.com/PC2005-cloud/dsh-pet"
REVISION = "41adc398ee51c7cd966e01f8d97a906c7a363199"
PREVIEW = f"{REPOSITORY}/tree/{REVISION}/dsh-pet/assets/preview"
INPUT_SIZE = (220, 124)
# Every clip shares the same subject placement; never center or scale a frame
# individually. Preserve airborne offsets and hand/prop movement on this crop.
CROP = (44, -5, 176, 127)  # Right/bottom exclusive, extends to transparent padding.
SIZE = (144, 144)
MAX_BYTES = 5 * 1024 * 1024


@dataclass(frozen=True)
class Clip:
    stem: str
    sha256: str
    start: int
    end: int  # Exclusive.
    step: int
    time_percent: int = 100
    mirror: bool = False


CLIPS = {
    "idle": Clip("daiji-huxi-xiuxian",
                 "ab23562dafea476fd136909e4405b90150c7e9434a9e9d2ed4cb73d9f33ddce9",
                 0, 120, 4),
    # Use just the moving side pose, not the source's frontal start and finish.
    "walk": Clip("pangxie-zoulu",
                 "224fdf6076f8aec14fdaab894d2d179d91bdda2ac5d78af5ae86d438d085e096",
                 62, 81, 1, mirror=True),
    "wave": Clip("dianji-huiying-yuanqi-huishou",
                 "36daf6048b3038504d7dbe413545ad08f518cd723d2e1a7e828861818694975b",
                 24, 106, 4, 34),
    "feed": Clip("chi-baifan",
                 "bb0a0f528c2e86d40c1260342dd4f780bfdd1612c56d2092852813b078b16bd4",
                 16, 120, 4, 35),
    "play": Clip("yuandi-zhuanxin-wan-mofang",
                 "4c4c22c191dc9a0e4f32d99c8d6a54a11d9a0457650d4ab09b8a0ebfaf709abc",
                 0, 115, 5, 30),
    "stretch": Clip("chaoda-shenlanyao",
                    "8b051919ba7edf4cfda7a0e8160c2a17fc5061e91f65d74e8f236b336e70f784",
                    12, 112, 4, 32),
    "drag": Clip("beishubiao-tuozhuai-xuankong-fankui",
                 "0bb3db0356490ae264d5278b977c432099b8d5e253e59bcd69e1fee313230caf",
                 19, 49, 2),
    "working": Clip("gongzuozhuangtai-manglu-dianan",
                    "bab6cb7eff739bac96e8e593b34b842270a5252ae631c0912bb23ab47ebb9a47",
                    53, 86, 2),
    "celebrate": Clip("gongzuozhuangtai-queyue-qingzhu",
                      "59232775c660091beb5cbe8d8d3381ac04515291caf25ce93313c0fe85989173",
                      14, 95, 3, 30),
}


def extract(source: Path, clip: Clip) -> list[tuple[Image.Image, int]]:
    path = source / f"{clip.stem}.gif"
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != clip.sha256:
        raise ValueError(f"Invalid pinned GIF checksum: {path.name}")

    frames = []
    delays = []
    with Image.open(BytesIO(raw)) as gif:
        if gif.format != "GIF" or gif.size != INPUT_SIZE or gif.n_frames != 120:
            raise ValueError(f"Unexpected source format: {path.name}")
        for index, frame in enumerate(ImageSequence.Iterator(gif)):
            if index >= clip.end:
                break
            delay = frame.info.get("duration")
            if not isinstance(delay, int) or delay <= 0:
                raise ValueError(f"Invalid GIF duration: {path.name} frame {index}")
            delays.append(delay)
            if index >= clip.start and (index - clip.start) % clip.step == 0:
                rgba = frame.convert("RGBA")
                alpha = rgba.getchannel("A")
                extent = alpha.getbbox()
                if (alpha.getextrema() != (0, 255) or extent is None or
                        extent[0] < CROP[0] or extent[1] < CROP[1] or
                        extent[2] > CROP[2] or extent[3] > CROP[3]):
                    raise ValueError(f"Unexpected alpha or crop: {path.name} frame {index}")
                rgba = rgba.crop(CROP)
                if clip.mirror:
                    rgba = ImageOps.mirror(rgba)
                frames.append(rgba.resize(SIZE, Image.Resampling.LANCZOS))

    # Charge skipped frames' hold times to the retained predecessor. Scale the
    # cumulative timeline before rounding so frame rounding cannot cause drift.
    elapsed_ms = emitted_ms = 0
    manifest = []
    for index, frame in zip(range(clip.start, clip.end, clip.step), frames, strict=True):
        elapsed_ms += sum(delays[index:min(index + clip.step, clip.end)])
        scaled_ms = (elapsed_ms * clip.time_percent + 50) // 100
        duration = scaled_ms - emitted_ms
        if not 50 <= duration <= 2000:
            raise ValueError(f"Output hold outside 50..2000 ms: {path.name} frame {index}")
        manifest.append((frame, duration))
        emitted_ms = scaled_ms
    return manifest


def write_frame(path: Path, frame: Image.Image) -> str:
    frame.save(path, "WEBP", lossless=True, quality=100, method=6, exact=True)
    with Image.open(path) as stored:
        if stored.format != "WEBP" or stored.mode != "RGBA" or stored.size != SIZE or stored.n_frames != 1:
            raise ValueError(f"Unexpected output format: {path.name}")
        alpha = stored.getchannel("A")
        width, height = stored.size
        extent = alpha.getbbox()
        if (alpha.getextrema() != (0, 255) or extent is None or
                not (0 < extent[0] < extent[2] < width and 0 < extent[1] < extent[3] < height)):
            raise ValueError(f"Missing transparent margin: {path.name}")
        pixels = stored.tobytes()
        if pixels != frame.tobytes():
            raise ValueError(f"WebP round trip changed RGBA pixels: {path.name}")
        return hashlib.sha256(pixels).hexdigest()


def notice(manifest: dict) -> str:
    intro = f"""大肥鱼 / Whale maid — Dragonbone local motion test artwork

Source animation: PC2005-cloud / dsh-pet — {REPOSITORY}
Pinned source commit: {REVISION}
Preview directory: {PREVIEW}
Upstream license and credits: {REPOSITORY}/blob/{REVISION}/README.md#许可

Original character 溟月 by @上善无形 — https://space.bilibili.com/4456176
DeepSeek whale maid design by @ZipZipPipe — https://space.bilibili.com/4168597
Original character license statement: https://www.bilibili.com/opus/1247156596114456581
This is community fan art, not an official DeepSeek character or product. No
affiliation with or endorsement by DeepSeek or the upstream creators is implied.

The art in this folder, including modified frames, is CC BY-NC-SA 4.0
(Attribution–NonCommercial–ShareAlike 4.0 International), not the project's or
the upstream code's software license. Retain attribution and the source link,
credit modifications and share adaptations under the same terms for
noncommercial use. License text and warranty disclaimer:
https://creativecommons.org/licenses/by-nc-sa/4.0/legalcode

Dragonbone only prepares these assets for a local noncommercial test snapshot;
these files do not belong in the tracked application assets or a public build.
Only silent GIF previews were used; no audio, video, or upstream code is included.

Modifications by Dragonbone: composite GIF frames with Pillow, retain the sampled
frame indices below, crop all 220×124 originals to XYXY ({', '.join(map(str, CROP))}) with
transparent padding, mirror walk only from left- to right-facing, then Lanczos
resize the shared square to 144×144. This preserves consistent size and floor
position, including the source's real jumps. Save optimized lossless RGBA WebP
frames (quality=100, method=6, exact=true). Assign skipped frame hold times to
the preceding retained frame, proportionally scale the complete elapsed
timeline as below and round frame boundaries to milliseconds. poster.webp is
a byte-for-byte copy of the first idle frame. No new poses were generated.

Actions — source names and SHA-256, source indices [start, end), stride,
time scale and resulting total milliseconds:
"""
    lines = []
    for action, clip in CLIPS.items():
        total = sum(frame["durationMs"] for frame in manifest[action])
        lines.extend([f"- {action}: {clip.stem}.gif",
                      f"  {clip.sha256}",
                      f"  [{clip.start}, {clip.end}), stride {clip.step}, {clip.time_percent}%, {total} ms"])
    return intro + "\n".join(lines) + "\n"


def convert(source: Path, output: Path) -> None:
    if output.exists():
        raise ValueError(f"Refusing to overwrite existing output: {output}")
    normalized = {action: extract(source, clip) for action, clip in CLIPS.items()}
    with TemporaryDirectory(prefix=".dafeiyu-motion-", dir=output.parent) as staging:
        directory = Path(staging) / "frames"
        directory.mkdir()
        manifest = {}
        for action, frames in normalized.items():
            entries = []
            unique = set()
            for index, (frame, duration) in enumerate(frames):
                filename = f"{action}-{index:02d}.webp"
                unique.add(write_frame(directory / filename, frame))
                entries.append({"file": filename, "durationMs": duration})
            if len(unique) < 2:
                raise ValueError(f"No actual motion: {action}")
            manifest[action] = entries
        (directory / "poster.webp").write_bytes((directory / manifest["idle"][0]["file"]).read_bytes())
        (directory / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        (directory / "NOTICE").write_text(notice(manifest), encoding="utf-8")
        size = sum(path.stat().st_size for path in directory.iterdir())
        if size > MAX_BYTES:
            raise ValueError(f"Motion frames exceed budget: {size} bytes")
        directory.rename(output)
    print(f"{output}: {len(manifest)} actions, {sum(map(len, manifest.values()))} frames, {size} bytes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Directory of pinned silent GIF previews")
    parser.add_argument("output", type=Path, help="New output directory inside the local .artifacts cache")
    args = parser.parse_args()
    destination = args.output.resolve()
    artifacts = Path(__file__).resolve().parent.parent / ".artifacts"
    if artifacts not in destination.parents:
        parser.error(f"output must be inside {artifacts}")
    try:
        convert(args.source, destination)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Conversion failed: {error}\n")
