"""Verify the assembled Atlas catalog, including every tile of both angles."""

import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps


def inspect_tile(image):
    # Shadows and the translucent wall are not part of the silhouette.
    r, g, b, alpha = np.asarray(image, dtype=np.int16).transpose(2, 0, 1)
    solid = alpha >= 221
    y = np.flatnonzero(solid.any(axis=1))
    x = np.flatnonzero(solid.any(axis=0))
    if not len(x):
        raise ValueError("empty tile")
    margin = min(x[0], y[0], image.width - 1 - x[-1], image.height - 1 - y[-1])
    if margin <= 0:
        raise ValueError("opaque edge contact")
    # Distinguish shadowed red from the supporting muscles' peach tint.
    delta = r - np.maximum(g, b)
    red = solid & (r >= 86) & (delta >= 43) & (delta * 100 >= 39 * r)
    if red.sum() < max(12, 0.001 * solid.sum()):
        raise ValueError("primary muscle hidden")
    sample = ImageOps.contain(image, (112, 112), method=Image.Resampling.BOX)
    pixels = np.asarray(sample, np.float32) / 255
    pixels[:, :, :3] *= pixels[:, :, 3:4]
    return pixels


def inspect_view(path, grid, frames):
    w, h, cols, count = grid
    if min(grid) < 1 or len(frames) < 2 or set(frames) != set(range(count)):
        raise ValueError("invalid timeline or grid")
    sizes = (w * cols, h * ((count + cols - 1) // cols))
    samples = []
    with Image.open(path) as atlas:
        if (
            atlas.format != "WEBP"
            or atlas.mode != "RGBA"
            or atlas.n_frames != 1
            or atlas.size != sizes
            or max(sizes) > 4096
        ):
            raise ValueError("unsupported atlas")
        for i in range(count):
            x, y = i % cols * w, i // cols * h
            try:
                samples.append(inspect_tile(atlas.crop((x, y, x + w, y + h))))
            except ValueError as exc:
                raise ValueError(f"tile {i}, {exc}") from exc

    # Compare the loop seam to typical movement, allowing long holds.
    sequence = np.stack(samples)[frames]
    mass = sequence[:, :, :, 3].sum(axis=(1, 2))
    change = np.abs(sequence - np.roll(sequence, -1, axis=0)).sum(axis=(1, 2, 3))
    steps = change / (2 * (mass + np.roll(mass, -1)))
    active = steps[:-1][steps[:-1] > 0.0001]
    if not len(active):
        raise ValueError("motionless demo")
    if steps[-1] > max(0.025, 1.8 * np.percentile(active, 95)):
        raise ValueError("abrupt loop seam")


def audit(directory):
    targets = json.loads(Path(__file__).with_name("targets.json").read_text("utf-8"))
    index = json.loads((directory / "index.json").read_text("utf-8"))
    if list(index) != list(targets):
        raise ValueError("Unexpected exercise catalog or order")
    with Image.open(directory / "posters.webp") as sheet:
        if sheet.size != (256 * 6, 256 * ((len(index) + 5) // 6)):
            raise ValueError("Unexpected poster dimensions")
        # Match the Flutter loader's crop of each centered, square thumbnail.
        for i, (kind, spec) in enumerate(index.items()):
            aspect = spec["posterAspect"]
            if not 1 / 256 <= aspect <= 256:
                raise ValueError(f"{kind}, invalid poster aspect")
            y, x = divmod(i, 6)
            dx = round(128 * (1 - min(1, aspect)))
            dy = round(128 * (1 - min(1, 1 / aspect)))
            try:
                inspect_tile(
                    sheet.crop(
                        (
                            x * 256 + dx,
                            y * 256 + dy,
                            (x + 1) * 256 - dx,
                            (y + 1) * 256 - dy,
                        )
                    )
                )
            except ValueError as exc:
                raise ValueError(f"{kind} poster, {exc}") from exc
    checked = 0
    for i, (kind, spec) in enumerate(index.items()):
        if spec["index"] != i or len(spec["views"]) != 2:
            raise ValueError(f"Unexpected position or camera count for {kind}")
        for angle, grid in enumerate(spec["views"]):
            path = directory / f"{kind}-{angle}.webp"
            try:
                inspect_view(path, grid, spec["frames"])
            except ValueError as exc:
                raise ValueError(f"{path.name}, {exc}") from exc
            checked += len(spec["frames"])
    print(f"Verified {len(index)} exercises, {checked} playback frames")


if __name__ == "__main__":
    audit(Path(sys.argv[1]))
