"""Create original CC0 test artwork in the data-only dafeiyu three-view ZIP layout.

No upstream artwork or Python desktop-pet runtime is included. The side view faces
left, matching the upstream convention checked by the Android adapter.
"""

import argparse
from pathlib import Path
import zipfile

from create_sample_pet_pack import sprite


def create(destination: Path):
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        raise SystemExit(f"Refusing to overwrite existing file: {destination}")
    with zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("sprites/正面.png", sprite("idle", 0))
        archive.writestr("sprites/侧面.png", sprite("walk", 0, facing="left"))
        archive.writestr("sprites/背面.png", sprite("climb", 0))
        archive.writestr("README.md", "小芽龙三视图兼容测试样例。原创程序绘制，CC0-1.0。\n"
                         "仅复用三视图文件命名；不含大肥鱼原画和第三方程序。\n"
                         "三张示意图仅用于检验正面/左向侧面/攀爬图片映射。\n")
        archive.writestr("LICENSE", "CC0-1.0: original procedural sample artwork dedicated to the public domain.\n")
    print(destination.resolve())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    create(parser.parse_args().destination)
