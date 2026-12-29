from math import cos, pi, sin, sqrt

import numpy as np


def apply(v, faces, uv, mats, weights, groups, mask):
    # Swept marble curls on top of a close crop. They share the head transform.
    points = []
    tris = []

    def unit(a):
        return a / (np.linalg.norm(a) or 1)

    def lock(seq, width, seed):
        steps = len(seq)
        around = 10
        start = len(v) + len(points)
        for j, q in enumerate(seq):
            t = j / (steps - 1)
            tangent = unit(seq[min(j + 1, steps - 1)] - seq[max(j - 1, 0)])
            ax = unit(np.cross(tangent, q - np.array([0, 0.021, 1.691])))
            ay = unit(np.cross(tangent, ax))
            scale = width * (0.028 + 0.972 * sin(t * pi) ** 0.48) * (1.13 - 0.27 * t)
            for i in range(around):
                a = 2 * pi * i / around
                f = scale * (1 + 0.075 * cos(4 * a + t * 3 + seed))
                points.append(q + f * (ax * cos(a) + ay * sin(a) * 0.8))
                if j:
                    u = start + (j - 1) * around + i
                    w = start + (j - 1) * around + (i + 1) % around
                    tris.extend([(u, w, u + around), (u + around, w, w + around)])

    for i in range(-6, 7):
        seq = []
        for t in np.linspace(0, 1, 18):
            # Sweep curls from the front hairline towards the crown.
            phi = 1.235 - 0.012 * i * i - 2.45 * t + 0.085 * sin(i * 1.94 + t * 5)
            theta = (
                0.179 * i
                + 0.153 * sin(t * 5 + i * 0.195 - 0.25)
                + 0.028 * sin(i * 7.42 + t * 8)
            )
            fx, fy, fz = sin(theta), cos(theta) * sin(phi), cos(theta) * cos(phi)
            lift = (
                0.0005
                + (0.0065 + 0.003 * cos(2 * i + 6 * t)) * sin(t * pi) ** 0.65
                + 0.003 * sin(t * 13 + i * 1.08)
                - 0.021 * (2 * t - 1) ** 6
            )
            seq.append(
                np.array(
                    [
                        (0.088 + lift) * fx,
                        0.013 + (0.111 + lift) * fy,
                        1.699 + (0.106 + lift) * fz,
                    ]
                )
            )
        lock(seq, 0.0135 + 0.003 * sin(i * 1.7), i)
    for s in (-1, 1):
        for i in range(4):
            seq = []
            for t in np.linspace(0, 1, 12):
                phi = 0.84 - 1.88 * t
                z = 1.72 + 0.011 * i + 0.008 * sin(6 * t + i * 0.36) - 0.03 * t
                x = s * 0.0855 * cos(phi) * sqrt(1 - ((z - 1.70) / 0.112) ** 2)
                y = 0.013 + 0.101 * sin(phi)
                seq.append(np.array([x, y, z]))
            lock(seq, 0.009, i)
    w = np.zeros((len(points), len(groups)))
    w[:, groups.index("Head")] = 1.0
    for k in mask:
        mask[k] = np.pad(mask[k], (0, len(points)))
    return (
        np.vstack([v, points]),
        np.vstack([faces, np.array(tris, dtype=np.int32)]),
        np.concatenate([uv, np.zeros((len(tris), 3, 2))]),
        np.concatenate([mats, np.ones(len(tris))]),
        np.concatenate([weights, w]),
    )
