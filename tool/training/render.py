"""Render the Blender pose cache in a headless OpenGL studio and pack WebP sheets."""

import json
import math
import sys
from pathlib import Path
from typing import NamedTuple

import moderngl as gl
import numpy as np
from material import FRAG
from PIL import Image

HERE = Path(__file__).parent


class Profile(NamedTuple):
    height: tuple[int, int]  # Longest edge for each camera.
    pixels: int  # Budget for occupied tiles; the last row can contain padding.
    quality: int
    lift_chest: bool = False


DEFAULT = Profile((590, 504), 7_500_000, 81)
FOCUS = Profile((820, 646), 13_800_000, 86)
CHEST = Profile((744, 642), 12_700_000, 84, True)
PROFILES = {
    "wallPushUp": FOCUS,
    "shoulderTaps": FOCUS,
    "mountainClimbers": FOCUS,
    "lateralRaise": FOCUS,
    "bicepsCurl": FOCUS,
    "dumbbellReverseLunge": FOCUS,
    "shoulderPress": FOCUS,
    "pushUp": CHEST,
    "kneePushUp": CHEST,
}

VERT = """#version 330
in vec3 vertex;
in vec3 normal;
in vec2 tex;
in vec2 info;
in vec4 muscles;
in vec4 neutral;
out vec4 anatomy;
out vec3 rest;
out float relief;
uniform mat3 camera;
uniform vec4 bounds;
out vec3 N;
out vec2 uv;
out vec3 position;
out vec2 tag;
void main(){
    vec3 loc=camera*vertex;
    gl_Position=vec4((loc.xy-bounds.xy)*bounds.zw, -loc.z*.33, 1.);
    N=normal;
    uv=tex;
    position=vertex;
    tag=info;
    anatomy=muscles;
    rest=neutral.xyz;
    relief=neutral.w;
}
"""

SHADOW = """#version 330
in vec3 vertex;
uniform mat3 lamp;
void main(){
    vec3 l=lamp*vertex;
    gl_Position=vec4(l.x*.5,l.y*.5,-l.z*.36,1.);
}
"""
GROUND = """#version 330
in vec3 vertex;
uniform mat3 camera;
uniform vec4 bounds;
out vec3 point;
void main(){
    vec3 loc=camera*vertex;
    gl_Position=vec4((loc.xy-bounds.xy)*bounds.zw, -loc.z*.33, 1.);
    point=vertex;
}
"""
GROUND_COLOR = """#version 330
in vec3 point;
out vec4 fragColor;
uniform sampler2D shadowMap;
uniform mat3 lamp;
uniform vec4 bounds;
uniform vec2 size;
uniform int wall;
void main(){
    vec3 ray=lamp*point;
    vec2 u=ray.xy*.25+.5;
    float dz=.5-ray.z*.18;
    float z=texture(shadowMap,u).r;
    float blur=.005;
    float s=0.;
    for (int i=0;i<32;i++){
        float a=float(i)*2.39996;
        vec2 off=vec2(cos(a),sin(a))*sqrt(float(i)/32.);
        float d=dz-texture(shadowMap,u+off*blur).r;
        s+=smoothstep(.0,.004,d)*(1.-smoothstep(.002,.052,d));
    }
    vec2 edge=min(gl_FragCoord.xy,size-gl_FragCoord.xy);
    float vignette=smoothstep(.0,.06,min(edge.x/size.x,edge.y/size.y));
    float opacity=s*.012*vignette;
    if(wall==1)opacity=(.44+opacity)*vignette;
    fragColor=vec4(wall==1 ? vec3(.52,.51,.64) : vec3(.16,.145,.24),opacity);
}
"""


def orientation(yaw, pitch):
    a, e = np.radians([yaw, pitch])
    return np.array(
        [
            [np.cos(a), -np.sin(a), 0],
            [-np.sin(a) * np.sin(e), -np.cos(a) * np.sin(e), np.cos(e)],
            [np.sin(a) * np.cos(e), np.cos(a) * np.cos(e), np.sin(e)],
        ],
        dtype="f",
    )


def unit(a):
    return a / np.maximum(np.linalg.norm(a, axis=-1, keepdims=True), 1e-9)


def lamp(camera):
    direction = unit(camera.T @ np.array([-0.57, 0.63, 0.61]) + np.array([0, 0, 0.49]))
    x = unit(np.cross(direction, [0, 0, 1]))
    return np.array([x, np.cross(x, direction), direction], dtype="f")


def plates():
    # Turned rubber weights with recessed end plates and a stainless grip.
    p = []
    for s in (-1, 1):
        for a, b, r0, r1, mat in [
            (0, 0.067, 0.017, 0.017, 3),
            (0.068, 0.074, 0.022, 0.022, 2),
            (0.073, 0.073, 0.001, 0.067, 2),
            (0.073, 0.081, 0.067, 0.078, 2),
            (0.081, 0.124, 0.078, 0.078, 2),
            (0.124, 0.129, 0.078, 0.078, 4),
            (0.129, 0.137, 0.078, 0.078, 2),
            (0.137, 0.145, 0.078, 0.068, 2),
            (0.145, 0.145, 0.068, 0.053, 2),
            (0.145, 0.141, 0.053, 0.048, 2),
            (0.141, 0.141, 0.048, 0.015, 2),
            (0.141, 0.143, 0.015, 0.015, 3),
            (0.143, 0.143, 0.015, 0, 3),
        ]:
            for i in range(8):
                q = []
                for angle, rad, z in [
                    (i, r0, a),
                    (i + 1, r0, a),
                    (i + 1, r1, b),
                    (i, r1, b),
                ]:
                    sine, cosine = (
                        math.sin(angle * math.tau / 8),
                        math.cos(angle * math.tau / 8),
                    )
                    q.append([rad * cosine, rad * sine, s * z])
                for tri in [[0, 1, 2], [2, 3, 0]]:
                    v = np.asarray([q[j] for j in tri])
                    n = unit(np.cross(v[1] - v[0], v[2] - v[0])) * s
                    for vert in v:
                        p.append([*vert, *n, 0, 0, mat, 0])
    return np.array(p, dtype="f")


class Studio:
    def __init__(self, src, work):
        ctx = self.ctx = gl.create_standalone_context()
        obj = self.obj = ctx.program(vertex_shader=VERT, fragment_shader=FRAG)
        self.textures = []
        for i, (piece, sample) in enumerate(
            [
                ("head_color", "skin"),
                ("body_color", "uniformMap"),
                ("body_normal", "nBody"),
                ("head_normal", "nHead"),
            ]
        ):
            image = Image.open(src / f"m026_{piece}.tga").convert("RGB")
            tex = ctx.texture(image.size, 3, image.tobytes("raw", "RGB", 0, -1))
            tex.build_mipmaps()
            tex.use(i)
            obj[sample] = i
            self.textures.append(tex)
        with np.load(work / "body.npz") as data:
            self.tri = data["faces"]
            self.indices = self.tri.reshape(-1)
            self.weight = np.pad(plates(), ((0, 0), (0, 8)))
            self.body = np.zeros((len(self.indices), 18), dtype="f")
            self.body[:, 6:8] = data["uv"].reshape(-1, 2)
            self.body[:, 8] = data["mats"].repeat(3)
            self.body[:, 9] = data["rest"][self.indices, 2]
            self.body[:, 12] = data["shorts"][self.indices]
            self.body[:, 13] = data["shoes"][self.indices]
            self.body[:, 14:17] = data["rest"][self.indices]
            self.body[:, 17] = data["relief"][self.indices]
            self.regions = {
                k: data[k]
                for k in data.files
                if k not in ("rest", "faces", "uv", "mats", "relief", "shorts", "shoes")
            }
        self.meta = json.loads((HERE / "targets.json").read_text(encoding="utf-8"))
        self.views = json.loads((HERE / "cameras.json").read_text(encoding="utf-8"))
        self.buf = ctx.buffer(reserve=self.body.nbytes + 2 * self.weight.nbytes)
        self.model = ctx.vertex_array(
            obj,
            [
                (
                    self.buf,
                    "3f 3f 2f 2f 4f 4f",
                    "vertex",
                    "normal",
                    "tex",
                    "info",
                    "muscles",
                    "neutral",
                )
            ],
        )
        self.shadow = ctx.program(
            vertex_shader=SHADOW, fragment_shader="#version 330\nvoid main(){}"
        )
        self.caster = ctx.vertex_array(self.shadow, [(self.buf, "3f 60x", "vertex")])
        self.zmap = ctx.depth_texture((1024, 1024))
        self.zmap.compare_func = ""
        self.lightbuffer = ctx.framebuffer(depth_attachment=self.zmap)
        self.ground = ctx.program(vertex_shader=GROUND, fragment_shader=GROUND_COLOR)
        self.obj["shadowMap"] = 4
        self.ground["shadowMap"] = 4
        base = np.array(
            [
                [-3, -3, 0],
                [3, -3, 0],
                [-3, 3, 0],
                [3, 3, 0],
                [-0.4, 0.755, 0],
                [0.4, 0.755, 0],
                [-0.4, 0.755, 1.70],
                [0.4, 0.755, 1.70],
            ],
            "f",
        )
        self.plane = ctx.vertex_array(
            self.ground, [(ctx.buffer(base.tobytes()), "3f", "vertex")]
        )

    def choose(self, kind, lifts):
        info = self.meta[kind]
        for j, k in enumerate(["primary", "secondary"]):
            vals = [self.regions[kind_id] for kind_id in info[k]]
            self.body[:, 10 + j] = np.maximum.reduce(vals)[self.indices] if vals else 0
        self.peaks = self.views[kind]["peaks"]
        self.raise_delt = kind in ("jumpingJacks", "shoulderPress")
        if self.raise_delt:
            self.front = self.body[:, 10].copy()
            self.over = self.regions["overhead"][self.indices]
        self.lifts = lifts
        self.profile = PROFILES.get(kind, DEFAULT)
        self.obj["liftChest"].value = self.profile.lift_chest

    def effort(self, phase):
        dist = min(
            (abs(((phase - p + 0.5) % 1) - 0.5) for p in self.peaks), default=0.5
        )
        return (
            0.82
            if not self.peaks
            else 0.13
            + 0.87 * math.exp(-((dist * (6 if len(self.peaks) == 1 else 9)) ** 2))
        )

    def activate(self, phase):
        if self.raise_delt:
            factor = self.lifts[round(phase * len(self.lifts)) % len(self.lifts)]
            self.body[:, 10] = np.maximum(self.front, factor * self.over)
        self.obj["effort"].value = self.effort(phase)

    def set_view(self, camera, box, w, h):
        self.w, self.h = w, h
        ctx = self.ctx
        for prg in [self.obj, self.shadow, self.ground]:
            prg["lamp"].write(lamp(camera).T.copy().tobytes())
        for prg in [self.obj, self.ground]:
            prg["camera"].write(camera.T.copy().tobytes())
            prg["bounds"].value = tuple(box)
        self.ground["size"].value = (w * 2, h * 2)
        if hasattr(self, "fb"):
            self.fb.release()
        self.fb = ctx.simple_framebuffer((w * 2, h * 2), components=4)

    def mesh(self, points, bars):
        face = points[self.tri]
        normal = np.cross(face[:, 1] - face[:, 0], face[:, 2] - face[:, 0])
        smooth = unit(
            np.stack(
                [
                    np.bincount(
                        self.indices, weights=n.repeat(3), minlength=len(points)
                    )
                    for n in normal.T
                ],
                axis=1,
            )
        )
        self.body[:, :3] = points[self.indices]
        self.body[:, 3:6] = smooth[self.indices]
        self.buf.write(self.body.tobytes())
        n = len(self.body)
        for bar in bars:
            geom = self.weight.copy()
            geom[:, :3] = self.weight[:, :3] @ bar[:3, :3].T + bar[:3, 3]
            geom[:, 3:6] = self.weight[:, 3:6] @ bar[:3, :3].T
            self.buf.write(geom.tobytes(), offset=n * 72)
            n += len(geom)
        return n

    def draw(self, points, bars, wall=False):
        n = self.mesh(points, bars)
        self.ctx.enable_only(gl.DEPTH_TEST)
        self.lightbuffer.use()
        self.lightbuffer.clear()
        self.caster.render(vertices=n)
        self.fb.use()
        self.fb.clear(0, 0, 0, 0)
        self.zmap.use(4)
        self.ground["wall"] = 0
        self.plane.render(mode=gl.TRIANGLE_STRIP, vertices=4)
        if wall:
            self.ground["wall"] = 1
            # Keep the working arms visible even from the far camera.
            self.ctx.disable(gl.DEPTH_TEST)
            self.plane.render(mode=gl.TRIANGLE_STRIP, vertices=4, first=4)
            self.ctx.enable(gl.DEPTH_TEST)
        self.model.render(vertices=n)
        raw = self.fb.read(components=4, alignment=1)
        pixels = Image.frombytes("RGBA", self.fb.size, raw, "raw", "RGBA", 0, -1)
        return pixels.resize((self.w, self.h), Image.Resampling.LANCZOS)


def framing(camera, points, bars):
    xy = points.reshape(-1, 3) @ camera[:2].T
    low, high = xy.min(axis=0), xy.max(axis=0)
    if len(bars[0]):
        weights = bars.reshape(-1, 4, 4)
        for sign in (-1, 1):
            ends = (weights[:, :3, 3] + weights[:, :3, 2] * (sign * 0.114)) @ camera[
                :2
            ].T
            high = np.maximum(high, ends.max(axis=0) + 0.084)
            low = np.minimum(low, ends.min(axis=0) - 0.084)
    low -= [0.055, 0.058]
    high += [0.055, 0.028]
    size = high - low
    return np.array([*((low + high) * 0.5), *(2 / size)]), size


def tile_dimensions(size, count, target, pixels):
    # Round up to even texel edges for the WebP chroma planes. Fit the
    # whole atlas inside a 4096² texture including on older phones.
    factor = min(target / max(size), math.sqrt(pixels / (count * np.prod(size))))
    while True:
        w, h = (math.ceil(v * factor / 2) * 2 for v in size)
        cols = min(count, 4096 // w)
        rows = math.ceil(count / cols)
        if rows * h <= 4096:
            return w, h, cols, rows
        factor *= 0.969


def select_poses(points, bars, studio):
    # Share visually identical positions at the ends of repetitions, along
    # the return stroke and during holds. The timeline preserves the timing.
    markers = points[:, ::53]
    if len(bars[0]):
        ends = [
            bars[:, :, :3, 3] + offset * bars[:, :, :3, 2] for offset in (-0.148, 0.148)
        ]
        markers = np.concatenate([markers, *ends], axis=1)
    # A repeated pose can have a different highlight on the return stroke.
    pulse = np.zeros((len(points), 1, 3), "f")
    pulse[:, 0, 0] = [
        studio.effort(i / len(points)) * 0.072 for i in range(len(points))
    ]
    markers = np.concatenate([markers, pulse], axis=1)
    selected = [0]
    frames = []
    for i, marker_set in enumerate(markers):
        diff = markers[selected] - marker_set
        distance = np.einsum("ijk,ijk->ij", diff, diff).max(axis=1)
        closest = int(distance.argmin())
        if distance[closest] > 0.003**2:
            closest = len(selected)
            selected.append(i)
        frames.append(closest)
    return selected, frames


def pack(studio, kind, points, bars, angles, target, selected, output):
    camera = orientation(*angles)
    box, size = framing(camera, points, bars)
    n = len(selected)
    w, h, cols, rows = tile_dimensions(size, n, target, studio.profile.pixels)
    box[2:] = box[2:] * min(w / size[0], h / size[1]) * size / [w, h]
    studio.set_view(camera, box, w, h)
    sheet = Image.new("RGBA", (w * cols, h * rows))
    for j, i in enumerate(selected):
        studio.activate(i / len(points))
        im = studio.draw(points[i], bars[i], kind == "wallPushUp")
        # Keep the transparent guard band and antialiasing while keeping
        # low-coverage edge noise out of the alpha stream.
        a = im.getchannel("A")
        a = a.point([round(i / 17) * 17 for i in range(256)])
        im.putalpha(a)
        sheet.paste(im, ((j % cols) * w, (j // cols) * h))
    sheet.save(output, quality=studio.profile.quality, method=4)
    return [w, h, cols, n]


def build(src, work, dest):
    studio = Studio(src, work)
    spec = json.loads((work / "motions.json").read_text())
    manifest = {}
    dest.mkdir(exist_ok=True, parents=True)
    posters = Image.new("RGBA", (256 * 6, 256 * 5))
    if spec.keys() != studio.meta.keys() or spec.keys() != studio.views.keys():
        raise ValueError("Motion, target and camera catalogs must agree")
    for kind, (index, seconds) in spec.items():
        angles = studio.views[kind]["angles"]
        poster = studio.views[kind]["poster"]
        with np.load(work / f"{kind}.npz") as arrays:
            studio.choose(kind, arrays["lifts"])
            points, bars = arrays["points"], arrays["bars"]
        n = len(points)
        moment = round(poster * n) % n
        selected, frames = select_poses(points, bars, studio)
        camera = orientation(*angles[:2])
        box, size = framing(
            camera, points[moment : moment + 1], bars[moment : moment + 1]
        )
        poster_aspect = float(size[0] / size[1])
        box[2:] = 2 / max(size)
        studio.set_view(camera, box, 256, 256)
        studio.activate(poster)
        tile = studio.draw(points[moment], bars[moment], kind == "wallPushUp")
        posters.paste(tile, (index % 6 * 256, index // 6 * 256))
        views = []
        for i, target in enumerate(studio.profile.height):
            pair = angles[2 * i : 2 * i + 2]
            path = dest / f"{kind}-{i}.webp"
            spec_view = pack(studio, kind, points, bars, pair, target, selected, path)
            print(kind, i, spec_view, path.stat().st_size, flush=True)
            views.append(spec_view)
        manifest[kind] = {
            "duration": round(seconds * 1000),
            "poster": poster,
            "posterAspect": round(poster_aspect, 5),
            "index": index,
            "views": views,
            "frames": frames,
        }
    posters.save(dest / "posters.webp", quality=92, method=5)
    (dest / "index.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print("Total bytes:", sum(p.stat().st_size for p in dest.glob("*.webp")))


if __name__ == "__main__":
    source, directory, destination = sys.argv[1:]
    build(Path(source), Path(directory), Path(destination))
