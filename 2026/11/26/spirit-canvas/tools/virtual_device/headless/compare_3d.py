"""Compare the static 3D probe across fresh rendering processes."""

import json
import sys
from pathlib import Path

from PIL import Image, ImageChops


def red_silhouette(image):
    mask = bytearray()
    for y in range(image.height):
        for x in range(image.width):
            red, green, blue = image.getpixel((x, y))
            mask.append(red > 90 and red > 1.8 * green and red > 1.8 * blue)
    return mask


def compare(directory):
    with (
        Image.open(directory / "create.png") as first,
        Image.open(directory / "restore.png") as second,
    ):
        first = first.convert("RGB")
        second = second.convert("RGB")
    if first.size != second.size:
        raise ValueError("restored dimensions differ")
    diff = ImageChops.difference(first, second)
    maximum = max(high for low, high in diff.getextrema())
    changed = sum(
        n for n, color in diff.getcolors(diff.width * diff.height) if any(color)
    )
    left, right = red_silhouette(first), red_silhouette(second)
    metrics = {
        "originalRedPixels": sum(left),
        "restoredRedPixels": sum(right),
        "changedPixels": changed,
        "maximumChannelDifference": maximum,
        "sameSilhouette": left == right,
    }
    print(directory.name, json.dumps(metrics))
    if sum(left) < 100 or left != right or maximum > 1:
        raise ValueError(f"restored 3D pixels outside tolerance in {directory.name}")


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        compare(Path(arg))
