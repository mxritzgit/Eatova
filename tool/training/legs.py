"""Fitted training shorts, leg planes and bilateral lower-limb masks."""

import numpy as np


def _smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def _bell(x):
    return np.exp(-x * x)


def _profile(x, table):
    a, b = np.array(table).T
    return np.interp(x, a, b)


def sculpt(v, faces, mats, weights, groups, heads, mask, uv=None):
    """Shape in rest space so activation and the surface share the same skin."""
    if uv is None:
        raise ValueError("The shorts hem requires UV islands")
    x, y, z = v.T.copy()
    side, ax = np.sign(x), np.abs(x)
    u, vv = np.mean(uv, axis=1).T
    u = np.minimum(u, 1 - u)

    def vertices(f):
        selected = np.zeros(len(x), bool)
        selected[faces[f]] = True
        return selected

    # The skin, hem lining and outer cloth overlap in height. Classify them
    # on their original islands before changing the length of the garment.
    short = vertices((u < 0.28) & (vv > 0.811) & (mats == 0))
    short &= (z > 0.55) & (z < 0.975)
    skin = vertices((u < 0.28) & (vv < 0.811) & (vv > 0.52) & (mats == 0))
    skin &= (z > 0.08) & (z < 0.69)
    lining = vertices((u > 0.32) & (u < 0.35) & (mats == 0))
    lining &= ~(skin | short) & (z > 0.58) & (z < 0.68)
    shoe = vertices((vv < 0.28) & (u > 0.205) & (mats == 0))
    shoe &= z < 0.15
    lower = (skin | lining | short) & (z < 0.935) & (ax < 0.23) & ~shoe
    waist = (ax < 0.226) & (z > 0.846) & (z <= 1.01)
    # Use the old hidden seam as a narrow turn-in beneath the short hem.
    k = _smooth(0.525, 0.67, z)
    leg_z = z + 0.073 * k
    fabric_z = _profile(
        z,
        [
            (0.585, 0.712),
            (0.600, 0.724),
            (0.627, 0.738),
            (0.679, 0.768),
            (0.746, 0.8),
            (0.783, 0.82),
            (0.85, 0.865),
            (0.891, 0.896),
            (0.925, 0.925),
            (0.97, 0.97),
        ],
    )
    hem_z = _profile(z, [(0.60, 0.724), (0.618, 0.733), (0.657, 0.738), (0.67, 0.75)])
    h = np.where(short, fabric_z, np.where(lining, hem_z, leg_z))
    h = np.where(lower, h, z)
    # Circumferential parameter, 0 at anterior and pi at the calf.
    old_x = _profile(
        z,
        [
            (0.09, 0.117),
            (0.21, 0.117),
            (0.37, 0.108),
            (0.5, 0.103),
            (0.6, 0.098),
            (0.79, 0.09),
        ],
    )
    old_y = _profile(
        z,
        [
            (0.1, -0.022),
            (0.2, -0.022),
            (0.31, -0.018),
            (0.4, 0),
            (0.495, 0.023),
            (0.605, 0.022),
            (0.74, 0.018),
        ],
    )
    theta = np.arctan2(ax - old_x, y - old_y)
    sx, sy = np.sin(theta), np.cos(theta)

    # Tibial ridge, dual gastrocnemius heads and tapering Achilles tendon.
    def peak(a, radius, center, span, slope=0):
        return _bell(
            2 * np.sin((theta - a - slope * (h - center)) * 0.5) / radius
        ) * _bell((h - center) / span)

    calf1 = peak(2.66, 0.53, 0.354, 0.079, 1.25)
    calf2 = peak(-2.78, 0.54, 0.335, 0.081, -1.2)
    tibia = peak(0.18, 0.27, 0.323, 0.112, -0.78)
    calf = _smooth(0.188, 0.299, h) * _smooth(0.459, 0.381, h)
    soleus = _smooth(0.167, 0.246, h) * _smooth(0.36, 0.29, h)
    tendon = peak(np.pi, 0.33, 0.215, 0.069)
    # Three characteristic anterior planes. Vastus medialis is the lowest
    # teardrop and rectus femoris sweeps diagonally towards the hip.
    outer = peak(0.976, 0.61, 0.649, 0.098, -1.85)
    inner = peak(-0.596, 0.53, 0.57, 0.068, -0.68)
    rectus = peak(0.08, 0.459, 0.663, 0.125, 1.58)
    medial_ham = peak(-2.67, 0.57, 0.67, 0.108, -2.35)
    lateral_ham = peak(2.369, 0.57, 0.643, 0.118, 2.85)
    adductor = peak(-1.6, 0.586, 0.692, 0.096, -0.96)
    patella = peak(-0.035, 0.56, 0.495, 0.03)
    groove_1 = peak(0.49, 0.136, 0.648, 0.089, 0.23)
    groove_2 = peak(-0.278, 0.161, 0.615, 0.077, 1.95)
    cut_ham = peak(2.967, 0.18, 0.666, 0.103, 0.215)
    definition = (
        0.012 * outer
        + 0.011 * inner
        + 0.012 * rectus
        + 0.011 * medial_ham
        + 0.012 * lateral_ham
        + 0.008 * adductor
        + 0.012 * calf1
        + 0.013 * calf2
        + 0.004 * tibia
        + 0.004 * tendon
        + 0.006 * patella
        - 0.003 * (groove_1 + groove_2 + cut_ham)
    )
    cx = _profile(
        h,
        [
            (0.1, 0.118),
            (0.2, 0.117),
            (0.36, 0.109),
            (0.46, 0.107),
            (0.5, 0.105),
            (0.565, 0.101),
            (0.704, 0.096),
            (0.8, 0.092),
        ],
    )
    cy = _profile(
        h,
        [
            (0.1, -0.018),
            (0.185, -0.018),
            (0.30, -0.017),
            (0.368, -0.01),
            (0.438, 0.009),
            (0.49, 0.019),
            (0.575, 0.021),
            (0.672, 0.016),
            (0.74, 0.012),
            (0.8, 0.01),
        ],
    )
    radius_x = _profile(
        h,
        [
            (0.1, 0.034),
            (0.188, 0.032),
            (0.232, 0.037),
            (0.285, 0.046),
            (0.327, 0.051),
            (0.366, 0.0535),
            (0.416, 0.052),
            (0.458, 0.05),
            (0.49, 0.053),
            (0.522, 0.054),
            (0.568, 0.063),
            (0.631, 0.071),
            (0.704, 0.078),
            (0.74, 0.083),
            (0.806, 0.091),
        ],
    )
    radius_y = _profile(
        h,
        [
            (0.1, 0.045),
            (0.191, 0.038),
            (0.245, 0.045),
            (0.293, 0.054),
            (0.355, 0.059),
            (0.4, 0.055),
            (0.456, 0.048),
            (0.491, 0.055),
            (0.529, 0.054),
            (0.595, 0.063),
            (0.65, 0.077),
            (0.715, 0.085),
            (0.745, 0.095),
            (0.798, 0.103),
        ],
    )
    # Keep separation underneath the cloth, even at the high stretch of a lunge.
    fabric = short.astype(float)
    detail = definition * np.where(short, 0.34, 1)
    trim = 0.001 * _bell((h - 0.726) / 0.006)
    rad_x = radius_x + detail + (0.006 + trim) * fabric
    rad_y = radius_y + detail + (0.007 + trim) * fabric
    ath_x = cx + rad_x * sx
    ath_y = cy + rad_y * sy
    blend = lower * _smooth(0.124, 0.226, h) * _smooth(0.823, 0.753, h)
    # Keep the original shoe collar and knee landmarks as sculpt references.
    blend *= 1 - 0.25 * _bell((h - 0.492) / 0.041) - 0.22 * _bell((h - 0.722) / 0.011)
    ax2 = ax + blend * (ath_x - ax)
    y2 = y + blend * (ath_y - y)
    # Shape the hip and gluteal fold with soft tailoring into the waistband.
    rear = _smooth(-0.005, -0.078, y)
    seat = _bell((ax - 0.08) / 0.081) * _bell((h - 0.867) / 0.083) * rear
    y2 -= 0.021 * seat + 0.003 * rear * _bell((h - 0.845) / 0.08)
    ax2 += 0.011 * _bell((ax - 0.167) / 0.053) * _bell((h - 0.858) / 0.069)
    # Unfold the jacket's return edge into a continuous band. Retain the
    # ring on either side while relaxing vertices along the original cloth.
    belt = (h > 0.855) & (h < 0.962) & (lower | waist)
    src, dst = faces.ravel(), np.roll(faces, -1, axis=1).ravel()
    take = belt[src]
    src, dst = src[take], dst[take]
    loc, remap = np.unique(src, return_inverse=True)
    count = np.bincount(remap)
    fields = np.column_stack(
        (
            x,
            y,
            h,
            weights[:, groups.index("L Thigh")],
            weights[:, groups.index("R Thigh")],
        )
    )
    for _ in range(54):
        fields[loc] = fields[loc] * 0.18 + 0.82 * np.column_stack(
            [np.bincount(remap, fields[dst, k]) / count for k in range(5)]
        )
    h[belt] = fields[belt, 2]
    strength = _smooth(0.85, 0.91, h) * _smooth(0.965, 0.925, h) * belt
    zx = np.abs(fields[:, 0])
    bx = ax + strength * (zx - ax)
    by = y + strength * (fields[:, 1] - y)
    # Keep weight gradients through the old turn-in. The skinning transforms
    # for the lumbar groups and pelvis are equivalent on this rig.
    for i, sidebone in enumerate(("L Thigh", "R Thigh")):
        ix = groups.index(sidebone)
        a = weights[:, ix]
        delta = (fields[:, 3 + i] - a) * strength
        weights[:, groups.index("Pelvis")] -= delta
        weights[:, ix] += delta
    upper = waist * _smooth(0.849, 0.889, h)
    # Remove the low loose edge of the old vest beneath the waistband.
    eq = np.arctan2(bx, by - 0.009)
    taper = _smooth(0.89, 0.99, h)
    welt = 0.0018 * _bell((h - 0.97) / 0.008)
    out_x = (0.173 + welt - 0.019 * taper) * np.sin(eq)
    out_y = 0.009 + (0.13 + welt - 0.016 * taper) * np.cos(eq)
    ax2 += upper * (out_x - ax2)
    y2 += upper * (out_y - y2)
    active = lower | waist
    v[active, 0] = side[active] * ax2[active]
    v[active, 1] = y2[active]
    v[active, 2] = h[active]

    # Soft edges keep the primary heads separated under interpolation.
    def put(key, a):
        mask[key][active] = np.clip(a[active], 0, 1)

    put(
        "calves",
        np.maximum(0.84 * calf, soleus * 0.58)
        * _smooth(0.23, -0.52, sy)
        * (0.45 + 0.72 * np.maximum(calf1, calf2) + 0.17 * soleus),
    )
    quad_heads = np.maximum.reduce([outer, inner, rectus])
    put(
        "quads",
        (1.29 * quad_heads**0.62 - 0.20 * (groove_1 + groove_2))
        * _smooth(0.504, 0.548, h)
        * _smooth(0.771, 0.717, h),
    )
    put(
        "hamstrings",
        (1.29 * np.maximum(medial_ham, lateral_ham) ** 0.6 - 0.23 * cut_ham)
        * _smooth(0.504, 0.56, h)
        * _smooth(0.79, 0.732, h),
    )
    put(
        "adductors",
        1.25 * adductor**0.62 * _smooth(0.533, 0.58, h) * _smooth(0.802, 0.723, h),
    )
    gluteal = (
        _bell((ax2 - 0.08) / 0.081)
        * _bell((h - 0.851) / 0.078)
        * _smooth(-0.004, -0.078, y2)
    )
    put("glutes", 1.55 * gluteal * _smooth(0.766, 0.818, h) * _smooth(0.931, 0.887, h))
    put("shorts", np.where(short | lining, 1.0, (0.5 + (0.997 - h) * 15) * (h > 0.865)))
    mask["shoes"][shoe] = 1
    if "relief" in mask:
        mask["relief"][active] += (260 * detail * blend)[active]
