"""Anatomical relief and locally refined topology for the neutral athlete."""

import numpy as np


def refine(v, faces, uv, mats, weights):
    """Conformingly bisect long edges, including any seam-side neighbour.

    Edge positions and skin weights are shared. UVs are interpolated per
    triangle so the old per-face UV domains stay separate.
    """
    for _ in range(3):
        edges = np.sort(np.stack((faces, np.roll(faces, -1, axis=1)), axis=2), axis=2)
        ends, rev = np.unique(edges.reshape(-1, 2), axis=0, return_inverse=True)
        a, b = ends.T
        x, y, z = (0.5 * (v[a] + v[b])).T
        x = np.abs(x)
        length = np.linalg.norm(v[a] - v[b], axis=1)
        torso = (z > 1.015) & (x < 0.188)
        core = torso & (y > 0.03) & (z < 1.45)
        threshold = np.where(core, 0.011, np.where(torso, 0.016, 0.022))
        split = (z > 0.196) & (x < 0.555) & (z < 1.505) & (length > threshold)
        if not split.any():
            break
        new_edge = np.full(len(a), -1, dtype=faces.dtype)
        new_edge[split] = np.arange(len(v), len(v) + split.sum())
        a, b = a[split], b[split]
        v = np.concatenate((v, (v[a] + v[b]) * 0.5))
        weights = np.concatenate((weights, (weights[a] + weights[b]) * 0.5))
        mid = new_edge[rev.reshape(-1, 3)]
        cuts = (mid >= 0).sum(axis=1)
        uv_mid = 0.5 * (uv + np.roll(uv, -1, axis=1))
        tri = [faces[cuts == 0]]
        coords = [uv[cuts == 0]]
        mat = [mats[cuts == 0]]

        for count in (1, 2, 3):
            idx = np.flatnonzero(cuts == count)
            if not len(idx):
                continue
            if count == 1:
                start = mid[idx].argmax(axis=1)
            elif count == 2:
                start = mid[idx].argmin(axis=1) + 1
            else:
                start = np.zeros(len(idx), dtype=int)
            col = (np.arange(3) + start[:, None]) % 3
            piv = idx[:, None], col
            ids = np.hstack((faces[piv], mid[piv]))
            text = np.concatenate((uv[piv], uv_mid[piv]), axis=1)
            if count == 1:
                pattern = [[0, 3, 2], [3, 1, 2]]
            elif count == 2:
                pattern = [[0, 3, 2], [2, 3, 4], [3, 1, 4]]
            else:
                pattern = [[0, 3, 5], [3, 1, 4], [4, 2, 5], [3, 4, 5]]
            tris = ids[:, pattern]
            tex = text[:, pattern]
            if count == 2:
                # The unsplit edge can be very short near a pole. Choose
                # the shorter diagonal rather than adding a thin sliver.
                alt = [[0, 3, 4], [0, 4, 2], [3, 1, 4]]
                q = v[ids]
                short = np.sum((q[:, 0] - q[:, 4]) ** 2, axis=1) < np.sum(
                    (q[:, 2] - q[:, 3]) ** 2, axis=1
                )
                tris[short] = ids[short][:, alt]
                tex[short] = text[short][:, alt]
            tri.append(tris.reshape(-1, 3))
            coords.append(tex.reshape(-1, 3, 2))
            mat.append(np.repeat(mats[idx], len(pattern)))

        faces, uv, mats = map(np.concatenate, (tri, coords, mat))
    return v, faces, uv, mats, weights


def _fade(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def _g(t):
    return np.exp(-np.square(np.clip(t, -15, 15)))


def sculpt(v, faces, mats, weights, groups, heads, mask):
    """Sculpt in the rest pose so colour and surface share the same skinning."""
    # Local units in mm. Preserve the arm openings, neckline, waist and head.
    ids = np.flatnonzero(
        (v[:, 2] > 1.01) & (v[:, 2] < 1.579) & (np.abs(v[:, 0]) < 0.194)
    )
    lateral, y, z = (1000.0 * v[ids]).T
    x = np.abs(lateral)
    sign = np.sign(lateral)
    flank = _fade((194 - x) / 39)
    base = _fade((z - 1010) / 55)
    region = base * flank * _fade((1579 - z) / 45)
    front = _fade((y - 7) / 70)
    dorsal = _fade((18 - y) / 70)
    side = _fade((x - 86) / 65)

    # Replace the straight drape of the jersey with a tapered waist. The
    # lower abdomen sits behind the chest and the ribs widen towards the axilla.
    waist = _g((z - 1115) / 127)
    torso = _g((z - 1318) / 103)
    dy = (-25.5 * waist - 8.5 * torso) * front
    dx = (-0.145 * waist + 0.077 * torso) * x
    dy += 7 * waist * dorsal

    # Paired rectus abdominis, linea alba and three tendinous intersections.
    # Their heights vary towards the outer edge, avoiding a rigid checkerboard.
    midline = _g(x / 8.5)
    panel = (1 - 0.73 * _g(x / 9)) * _fade((88 - x) / 34)
    white_line = _g((x - 75 - 0.020 * (z - 1180)) / 9.5)
    rows = np.zeros_like(z)
    for h, center, width, half in (
        (1086, 32, 34, 57),
        (1160, 37, 39, 34),
        (1222, 39, 42, 34),
        (1275, 41, 43, 26),
    ):
        pos = (x - center) / width
        elev = (z - h + (x - center) * 0.078) / half
        rows += np.exp(-0.77 * pos**2 - 0.71 * elev**2 - 0.38 * elev**4)
    line = np.zeros_like(z)
    for h in (1127, 1192, 1251):
        line += _g((z - h + 0.09 * (x - 38)) / 7)
    rectus = panel * _fade((z - 1015) / 78) * _fade((1310 - z) / 37)
    navel = _g(x / 9) * _g((z - 1121) / 9)
    dy += front * (
        13.8 * rows * (1 - 0.35 * midline)
        - 4.5 * line * panel
        - 4.2 * midline * _g((z - 1180) / 163)
        - 3.2 * white_line * _g((z - 1185) / 130)
        - 4 * navel
    )
    mask["abs"][ids] = region * front * rectus * (1 - 0.22 * line)

    # Obliques angle down towards the pubis. Serratus slips fan across
    # the lateral ribcage from the axilla, separated by soft valleys.
    flank_x = x - 115 - 0.092 * (z - 1140)
    oblique = _g(flank_x / 41) * _g((z - 1140 - 0.46 * flank_x) / 100)
    iliac = _g((z - 1063 - 0.63 * (x - 108)) / 10) * _g((x - 107) / 53)
    slips = np.zeros_like(z)
    for i in range(3):
        q = x - 133 + 7 * i
        slips += _g(q / 41) * _g((z - 1280 + 29 * i - 0.48 * q) / 14)
    lateral_front = _fade((y + 10) / 63)
    dx += 4.3 * oblique + 4.1 * slips * lateral_front
    dy += (8.6 * oblique - 4.3 * iliac + 8.5 * slips) * lateral_front
    mask["obliques"][ids] = (
        region * _fade((y + 54) / 90) * np.clip(1.47 * oblique + 0.48 * slips, 0, 1)
    )

    # Upper and lower pectoral heads inserting on the arm side. The
    # infrapectoral fold sweeps up at either end and into the arm pit.
    xp = (x - 86) / 83
    low = 1305 + 15 * xp**2 + 11 * xp
    high = 1453 - 12 * xp - 16 * xp**2
    medial = _fade((x - 1) / 17) * _fade((181 - x) / 31)
    lower = _fade((z - low) / 31)
    upper = _fade((high - z) / 51)
    pec = lower * upper * medial
    mass = _g((x - 94) / 85) * _g((z - 1360 - 0.10 * (x - 86)) / 78)
    fold = _g((z - low) / 10) * medial
    notch = midline * _g((z - 1362) / 87)
    collar = _g((z - 1444 - 0.081 * x) / 9) * _g((x - 82) / 74)
    delto_pec = _g((x - 146 + (z - 1414) * 0.45) / 11) * _g((z - 1410) / 41)
    dy += front * (
        17 * mass + 10 * pec - 6.4 * fold - 7 * notch + 4.9 * collar - 4.4 * delto_pec
    )
    mask["chest"][ids] = (
        region
        * front
        * _fade((z - low + 9) / 23)
        * _fade((high + 4 - z) / 31)
        * (1 - 0.71 * _g(x / 9))
        * _fade((174 - x - 0.32 * np.maximum(z - 1374, 0)) / 25)
    )

    # Lumbar columns, spinal sulcus, scapular relief, trapezius and
    # broad lateral fan of the latissimus dorsi.
    gutter = _g(x / 11) * _g((z - 1295) / 240)
    extensors = _g((x - 32) / 24) * _g((z - 1180) / 172)
    wide = _g((x - 105 - 0.34 * (z - 1260)) / 53) * _g((z - 1260) / 127)
    lat = wide * _fade((z - 1075) / 64) * _fade((1380 - z) / 47)
    scapula = _g((x - 113) / 49) * _g((z - 1380 + 0.33 * (x - 106)) / 58)
    trap_edge = 52 + 0.46 * (z - 1362)
    trapezius = (
        _fade((trap_edge + 29 - x) / 56)
        * _fade((z - 1232) / 72)
        * _fade((1585 - z) / 37)
    )
    strap = _g((x - 65 + 0.8 * (z - 1486)) / 40) * _g((z - 1486) / 58)
    upper_traps = _g((x - 43) / 38) * _g((z - 1424) / 90)
    dy -= dorsal * (
        13.1 * lat
        + 9.2 * extensors
        - 6.9 * gutter
        + 10 * scapula
        + 6.5 * trapezius
        + 6.7 * upper_traps
        + 9 * strap
    )
    dx += 10.1 * lat * _fade((36 - y) / 69) * side
    dz = 9.8 * strap * _fade((33 - y) / 77)
    mask["lats"][ids] = region * _fade((34 - y) / 84) * np.clip(lat * 1.6, 0, 1)
    mask["traps"][ids] = (
        region * dorsal * np.clip(trapezius + strap, 0, 1) * (1 - 0.49 * gutter)
    )
    mask["back"][ids] = (
        region
        * dorsal
        * np.clip(1.35 * extensors + 1.27 * scapula + 0.61 * trapezius, 0, 1)
        * (1 - 0.69 * gutter)
    )

    # Tendons between the clavicle and mastoid. The two neck seams share
    # their displacement field and remain joined throughout a head turn.
    neck = _g((z - 1518) / 62)
    tendon = _g((x - 29 - 0.39 * (z - 1495)) / 10) * neck
    dy += front * (5.8 * tendon - 3.7 * neck * _g(x / 16))
    dx += x * neck * 0.052
    v[ids, 0] += 0.001 * region * sign * dx
    v[ids, 1] += 0.001 * region * dy
    v[ids, 2] += 0.001 * region * dz

    # Match the elliptical waistband from legs.sculpt at the original
    # vest edge. Taper gently above it without the old jersey's flare.
    belt = _fade((1102 - z) / 82)
    theta = np.arctan2(x, y - 9)
    target_x = (154 - 19 * _fade((z - 1008) / 90)) * np.sin(theta)
    target_y = 9 + (114 - 2 * _fade((z - 1008) / 90)) * np.cos(theta)
    v[ids, 0] += belt * (sign * 0.001 * target_x - v[ids, 0])
    v[ids, 1] += belt * (0.001 * target_y - v[ids, 1])

    if "relief" in mask:
        mask["relief"][ids] += region * (
            front
            * (
                1.4 * rows
                + 1.5 * pec
                - 3.5 * notch
                - 3.3 * fold
                - 2.4 * line * panel
                - 2.2 * white_line * rectus
                - 1.8 * delto_pec
                - 1.9 * navel
                + 0.8 * slips
            )
            + dorsal * (1.1 * scapula + 1.2 * lat - 3.2 * gutter)
        )
