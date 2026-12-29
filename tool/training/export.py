"""Retarget the Eatova motion library to the sculpted Atlas athlete.

Run inside a fresh Blender background process; see docs/ATLAS-MOTION.md.
The intermediate files are build inputs, never loaded by the mobile app.
"""

import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = Path(__file__).parent.resolve()
sys.path.insert(0, str(HERE))
import arms
import hair
import legs
import torso
from movements import CLIPS, GRIP, X, Y, Z, frame, pose, smooth

# FBX faces -Y, the movement authoring space faces +Y.
TURN = Matrix.Rotation(math.pi, 4, "Z")


def local(z, x):
    return frame(Vector(), z, x)[1].to_matrix()


def map_frame(origin, dst, rot):
    return Matrix.Translation(dst) @ rot.to_4x4() @ Matrix.Translation(-origin)


def segment(src, end, a, b, ref=X, axis=X, breadth=1):
    rotation = (
        local(b - a, axis)
        @ Matrix.Diagonal(
            Vector((breadth, breadth, (b - a).length / (end - src).length))
        )
        @ local(end - src, ref).transposed()
    )
    return map_frame(src, a, rotation)


# Additional roll bones live only in the offline skinning pass.
ROLLS = 5


def forearm_name(side, index):
    return side + "Forearm" + (str(index) if index else "")


def prepare_arms(vertices, faces, groups, heads, weights):
    """Split the FBX's single forearm influence along the radius and ulna."""
    extra = []
    start, end = faces.flatten(), np.roll(faces, -1, axis=1).flatten()
    for side in ("L ", "R "):
        # Diffuse abrupt deltoid weights along connected mesh edges. Preserve
        # the torso influence, garment seams and total weight at every vertex.
        c, u = (groups.index(side + bone) for bone in ("Clavicle", "UpperArm"))
        total = weights[:, c] + weights[:, u]
        active = (total[start] > 0.05) & (total[end] > 0.05)
        src, dst = start[active], end[active]
        degree = np.bincount(src, minlength=len(vertices))
        amount = weights[:, u] / np.maximum(total, 1e-8)
        for _ in range(5):
            neighbours = np.bincount(src, amount[dst], minlength=len(vertices))
            amount = (amount + neighbours) / (1 + degree)
        weights[:, c] = total * (1 - amount)
        weights[:, u] = total * amount
        a = heads[side + "Forearm"]
        span = heads[side + "Hand"] - a
        forearm = groups.index(side + "Forearm")
        influence = weights[:, forearm].copy()
        along = (vertices - np.array(a)) @ np.array(span) / span.length_squared
        # The elbow and wrist inherit their adjacent bone's exact orientation.
        along = np.clip((along - 0.10) / 0.76, 0, 1) * ROLLS
        for index in range(ROLLS + 1):
            band = influence * np.maximum(0, 1 - np.abs(along - index))
            if index:
                groups.append(forearm_name(side, index))
                extra.append(band)
            else:
                weights[:, forearm] = band
    return np.column_stack([weights, *extra])


def joint_blends(vertices, groups, heads, weights):
    """Cache joint-centred offsets of vertices influenced by both bones."""
    blends = []
    for side in ("L ", "R "):
        for first, second, strength in (
            ("Clavicle", "UpperArm", 0.48),
            ("UpperArm", "Forearm", 0.76),
            ("Forearm" + str(ROLLS), "Hand", 0.88),
        ):
            a, b = side + first, side + second
            wa, wb = weights[:, groups.index(a)], weights[:, groups.index(b)]
            idx = np.flatnonzero((wa > 0.001) & (wb > 0.001))
            total = wa[idx] + wb[idx]
            offsets = vertices[idx] - np.array(heads[b])
            blends.append((a, b, idx, offsets, wb[idx] / total, strength * total))
    return blends


def preserve_volume(points, blends, maps):
    # Replace the chord of the linear skin blend with an arc about the joint.
    # Preserve the translation and scale contributions of the original FBX.
    for a, b, idx, offsets, t, strength in blends:
        first = maps[a].to_quaternion()
        delta = first.rotation_difference(maps[b].to_quaternion())
        # Pick the shoulder hemisphere around a slight forward raise.
        # Overhead reaches can pass 180 degrees relative to the T-pose.
        reference = delta.w + 0.25 * delta.x if a.endswith("Clavicle") else delta.w
        if reference < 0:
            delta.negate()
        angle = delta.angle
        if angle < 0.001:
            continue
        axis = np.array(delta.axis)
        radial = offsets - np.outer(offsets @ axis, axis)
        tangent = np.cross(axis, radial)
        x = np.cos(angle * t) - (1 - t + t * math.cos(angle))
        y = np.sin(angle * t) - t * math.sin(angle)
        correction = (
            radial * (x * strength)[:, None] + tangent * (y * strength)[:, None]
        )
        points[idx] += correction @ np.array(first.to_matrix()).T


def fingers(maps, heads, side, sign, hand, axis, direction, closed, flat):
    # The source digits already curl in the relaxed pose. Spread the fingers
    # and oppose the thumb for a planted palm, wrap them around loaded grips.
    for digit in range(5):
        transform = hand
        for joint, suffix in enumerate(("", "1", "2")):
            key = side + "Finger" + str(digit) + suffix
            if key not in heads:
                continue
            if digit:
                curl = 0
                if closed:
                    curl = (1.13, 0.62, 0.56)[joint] - 0.065 * (digit - 1)
                curl -= flat * (0.20 + 0.07 * (digit - 1), 0.16, -0.07)[joint]
                spread = (2.3 - digit) * 0.10 * flat if not joint else 0
                bend = Matrix.Rotation(sign * curl, 3, axis)
                if spread:
                    bend = (
                        Matrix.Rotation(spread * sign, 3, direction.cross(axis)) @ bend
                    )
            elif closed:
                bend = Matrix.Rotation(sign * (0.94, -0.49, -0.39)[joint], 3, axis)
                bend = (
                    Matrix.Rotation(-sign * (0.16, 0.36, 0.38)[joint], 3, direction)
                    @ bend
                )
            else:
                bend = Matrix.Rotation(
                    sign * flat * (0.98, 0.10, 0.06)[joint], 3, direction
                )
            center = transform @ heads[key]
            transform = map_frame(center, center, bend) @ transform
            maps[key] = transform


def retarget_arm(maps, heads, rig, kind, s, lr):
    def src(key):
        return heads[lr + key]

    shoulder = rig.shoulder(s)
    elbow = rig.parts[f"fore{s}"][0]
    closed = f"fist{s}" in rig.parts
    grip, q, _ = rig.parts[("fist" if closed else "hand") + str(s)]
    direction, thumb = q @ Z, q @ X
    normal = direction.cross(thumb) * s
    wrist = grip
    flat = 0
    if not closed:
        clearance = 0.755 - wrist.y if kind == "wallPushUp" else wrist.z
        # A quick reach takes the hand through the floor-contact band in a
        # few frames. Open the fingers over more of the approach instead.
        release = 0.245 if kind in ("shoulderTaps", "birdDog", "proneWRaise") else 0.115
        flat = smooth((release - clearance) / (release - 0.040))
        direction = (direction - normal * (flat * 0.070)).normalized()
    else:
        # Keep the middle of the handle in the pocket below the knuckles.
        # Its centre is offset from the line of the metacarpals.
        wrist = grip - direction * GRIP + normal * 0.032
        direction = (direction + normal * 0.13).normalized()
    palm = src("Finger2") - src("Hand")
    across = src("Finger1") - src("Finger4")
    hand_rot = local(direction, thumb) @ local(palm, across).transposed()
    maps[lr + "Clavicle"] = segment(
        src("Clavicle"),
        src("UpperArm"),
        maps["Spine2"] @ src("Clavicle"),
        shoulder,
        Z,
        rig.up,
    )
    upper = elbow - shoulder
    fore = wrist - elbow
    a = src("Forearm") - src("UpperArm")
    b = src("Hand") - src("Forearm")
    # Match the source elbow hinge to the target bend plane. Near extension
    # the plane is underdetermined, so carry the authored arm roll through it.
    ref = (
        Y
        if kind in ("jumpingJacks", "shoulderPress", "lateralRaise", "reverseFly")
        else X
    )
    baseline = (
        local(upper, rig.front if ref == Y else rig.side) @ local(a, ref).transposed()
    )
    hinge = a.cross(b).normalized()
    bend = upper.angle(fore)
    turn = baseline.to_quaternion()
    if bend > 0.14 or (kind == "shoulderPress" and bend > 0.001):
        actual = (
            local(upper, upper.cross(fore).normalized()) @ local(a, hinge).transposed()
        )
        blend = smooth((bend - 0.14) / 0.52)
        if kind == "shoulderPress":
            blend = smooth(bend / 0.14)
        turn = turn.slerp(actual.to_quaternion(), blend)
    maps[lr + "UpperArm"] = segment(
        src("UpperArm"), src("Forearm"), shoulder, elbow, hinge, turn @ hinge, 1.05
    )
    proximal = (turn @ b).rotation_difference(fore) @ turn
    distal = (hand_rot @ b).rotation_difference(fore) @ hand_rot.to_quaternion()
    for i in range(ROLLS + 1):
        rotation = proximal.slerp(distal, i / ROLLS)
        maps[forearm_name(lr, i)] = segment(
            src("Forearm"), src("Hand"), elbow, wrist, across, rotation @ across, 1.04
        )
    hand = map_frame(src("Hand"), wrist, hand_rot)
    maps[lr + "Hand"] = hand
    fingers(maps, heads, lr, s, hand, thumb, direction, closed, flat)


def transform(h, rig, kind):
    parts = rig.parts
    hip = rig.hip
    axes = parts["body"][1].to_matrix()
    r = axes @ Matrix.Diagonal(Vector((0.98, 1.08, 0.91)))
    # Compression of the blocking rig's spine must not shrink the head.
    body = map_frame(h["Pelvis"], hip, r)
    head_pos, head_rot, _ = parts["head"]
    cranium = head_pos - head_rot @ Vector((0, 0.026, 0.071))
    head = map_frame(h["Head"], cranium, head_rot.to_matrix())
    neck = segment(h["Neck"], h["Head"], body @ h["Neck"], cranium, axis=rig.side)
    maps = {k: body for k in ("Pelvis", "Spine", "Spine1", "Spine2")}
    maps["Neck"] = neck
    maps["Head"] = head
    for s, lr in [(-1, "L "), (1, "R ")]:

        def src(key, prefix=lr):
            return h[prefix + key]

        side = str(s)
        retarget_arm(maps, h, rig, kind, s, lr)
        top = parts["thigh" + side][0]
        knee = parts["shin" + side][0]
        foot, ankle_rot, _ = parts["foot" + side]
        maps[lr + "Thigh"] = segment(
            src("Thigh"), src("Calf"), top, knee, X, rig.side, 1.035
        )
        maps[lr + "Calf"] = segment(
            src("Calf"), src("Foot"), knee, foot, X, rig.side, 1.065
        )
        yaw = Matrix.Rotation(s * 0.165, 3, "Z")
        shoe = map_frame(
            src("Foot"),
            foot,
            ankle_rot.to_matrix() @ yaw @ Matrix.Diagonal(Vector((1, 0.89, 0.95))),
        )
        maps[lr + "Foot"] = maps[lr + "Toe0"] = shoe
    return maps


def load(source):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(
        filepath=str(source / "Sports_Male_04.fbx"),
        use_image_search=False,
        use_anim=False,
    )
    skin = next(o for o in bpy.context.scene.objects if o.type == "MESH")
    arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
    soften = skin.modifiers.new("Smooth contours", "SUBSURF")
    soften.levels = 1
    edited = skin.evaluated_get(bpy.context.evaluated_depsgraph_get())
    obj = edited.data
    names = [g.name.removeprefix("Bip01 ") for g in skin.vertex_groups]
    rest = TURN @ arm.matrix_world
    h = {b.name.removeprefix("Bip01 "): rest @ b.head_local for b in arm.data.bones}
    body = TURN @ skin.matrix_world
    verts = np.array([body @ v.co for v in obj.vertices])
    # Store only non-zero weights. Influences are normalized after import.
    weights = np.zeros((len(verts), len(names)))
    for i, v in enumerate(obj.vertices):
        for g in v.groups:
            weights[i, g.group] = g.weight
    weights /= weights.sum(axis=1, keepdims=True)
    assert np.isfinite(weights).all()
    obj.calc_loop_triangles()
    faces = np.array([t.vertices[:] for t in obj.loop_triangles], dtype=np.int32)
    loops = np.array([t.loops[:] for t in obj.loop_triangles])
    mats = np.array([t.material_index for t in obj.loop_triangles])
    uv = np.array([m.uv[:] for m in obj.uv_layers.active.data])[loops]
    print("Retargeted", len(verts), "vertices,", len(faces), "triangles")
    weights = prepare_arms(verts, faces, names, h, weights)
    if not np.allclose(weights.sum(axis=1), 1):
        raise ValueError("Arm skin weights must sum to one")
    return verts, faces, uv, mats, names, h, weights


def skin_points(verts, groups, names, maps, blends=()):
    matrices = np.array([maps.get(k, maps["Head"]) for k in names])
    # Rigid face and finger groups are evaluated along with the body.
    transforms = (groups @ matrices[:, :3].reshape(-1, 12)).reshape(-1, 3, 4)
    points = np.einsum("ijk,ik->ij", transforms[:, :, :3], verts) + transforms[:, :, 3]
    preserve_volume(points, blends, maps)
    return points


def bake(source, out):
    if not bpy.app.background:
        raise RuntimeError("Run as a separate background export")
    out.mkdir(exist_ok=True, parents=True)
    vertices, faces, uv, mats, groups, heads, weights = load(source)
    vertices, faces, uv, mats, weights = torso.refine(
        vertices, faces, uv, mats, weights
    )
    # Preserve the original bone weights through subdivision, then sculpt
    # every muscle in bind space. Surface colors follow the same skinning.
    keys = [
        "delts",
        "rearDelts",
        "biceps",
        "triceps",
        "forearms",
        "chest",
        "abs",
        "obliques",
        "lats",
        "back",
        "traps",
        "quads",
        "calves",
        "hamstrings",
        "adductors",
        "glutes",
        "shorts",
        "shoes",
        "relief",
    ]
    mask = {k: np.zeros(len(vertices)) for k in keys}
    inputs = vertices, faces, mats, weights, groups, heads, mask
    torso.sculpt(*inputs)
    arms.sculpt(*inputs)
    legs.sculpt(*inputs, uv=uv)
    vertices, faces, uv, mats, weights = hair.apply(
        vertices, faces, uv, mats, weights, groups, mask
    )
    for k, data in mask.items():
        if not np.all(np.isfinite(data)):
            raise ValueError(f"Invalid surface channel {k}")
        if k != "relief":
            np.clip(data, 0, 1, out=data)
    if not np.all(np.isfinite(vertices)) or not np.allclose(weights.sum(axis=1), 1):
        raise ValueError("Invalid sculpt or skin weights")
    blends = joint_blends(vertices, groups, heads, weights)
    np.savez(out / "body.npz", faces=faces, uv=uv, mats=mats, rest=vertices, **mask)
    spec = {}
    for index, (kind, seconds) in enumerate(CLIPS.items()):
        samples = max(48, min(160, round(seconds * 6) * 4))
        print("Baking", kind, samples, flush=True)
        motion = []
        bars = []
        lifts = []
        previous = None
        previous_arms = {}
        for i in range(samples + 1):
            rig = pose(kind, (i % samples) / samples)
            if previous:
                for key, (_, q, _) in rig.parts.items():
                    if abs(q.dot(previous[key][1])) < math.cos(math.radians(30)):
                        raise ValueError(f"Bone roll jump: {kind}, {key}, {i}")
            previous = rig.parts
            maps = transform(heads, rig, kind)
            # Check the final elbow, twist bands and fingers including the
            # seam. The source rig alone cannot detect retargeting flips.
            for key, matrix in maps.items():
                if key[2:].startswith(("UpperArm", "Forearm", "Hand", "Finger")):
                    rotation = matrix.to_quaternion()
                    if key in previous_arms and abs(
                        rotation.dot(previous_arms[key])
                    ) < math.cos(math.radians(24)):
                        raise ValueError(f"Arm roll jump: {kind}, {key}, {i}")
                    previous_arms[key] = rotation
            if i == samples:
                break
            points = skin_points(vertices, weights, groups, maps, blends)
            if not np.isfinite(points).all():
                raise ValueError(f"Invalid skin coordinates: {kind}, {i}")
            # Keep fabric, fingertips and the curved toe above the studio
            # floor even when the sole rolls on its forward edge.
            points[:, 2] = np.maximum(points[:, 2], 0.001)
            if kind == "wallPushUp":
                points[:, 1] = np.minimum(points[:, 1], 0.754)
            motion.append(points)
            lift = (
                sum(
                    (rig.parts[f"fore{s}"][0] - rig.shoulder(s)).normalized().z
                    for s in (-1, 1)
                )
                * 0.5
            )
            lifts.append(smooth((lift + 0.05) / 0.87))
            bars.append(
                [
                    np.array(Matrix.Translation(p) @ q.to_matrix().to_4x4())
                    for k, (p, q, _) in rig.parts.items()
                    if k.startswith("bar")
                ]
            )
        np.savez(
            out / (kind + ".npz"),
            points=np.array(motion, np.float32),
            bars=np.array(bars, np.float32),
            lifts=np.array(lifts, np.float32),
        )
        spec[kind] = [index, seconds]
    (out / "motions.json").write_text(json.dumps(spec))


if __name__ == "__main__":
    source, dest = sys.argv[sys.argv.index("--") + 1 :]
    bake(Path(source), Path(dest))
