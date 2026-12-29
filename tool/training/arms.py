"""Sculpt the upper extremities in the mesh bind pose before skinning."""

import numpy as np


def _unit(a):
    return a / max(np.linalg.norm(a), 1e-10)


def _ramp(x, a, b):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def _bell(x, center, width):
    return np.exp(-(((x - center) / width) ** 2))


def _arc(phi, center, width):
    # Circular distance avoids a seam on the inside of the arm.
    return np.exp(-((2 * np.sin((phi - center) * 0.5) / width) ** 2))


def _section(v, origin, axis, outer, front, lateral_center, front_center):
    delta = v - origin
    along = delta @ axis
    x = delta @ outer - lateral_center(along)
    y = delta @ front - front_center(along)
    theta = np.arctan2(y, x)
    radial = np.outer(np.cos(theta), outer) + np.outer(np.sin(theta), front)
    return along, theta, np.hypot(x, y), radial


def sculpt(v, faces, mats, weights, groups, heads, mask):
    """Add arm definition and muscle fields, leaving the grip and joints intact."""
    mask["overhead"] = np.zeros(len(v))
    for side, sign in (("R ", 1), ("L ", -1)):
        shoulder, elbow, wrist = [
            np.asarray(heads[side + part]) for part in ("UpperArm", "Forearm", "Hand")
        ]
        upper = _unit(elbow - shoulder)
        fore = _unit(wrist - elbow)
        # Blend the original crease with a smooth hinge-centred transition.
        # Keep the second and subsequent axial roll bands unchanged.
        near = np.flatnonzero(np.linalg.norm(v - elbow, axis=1) < 0.111)
        b0, b1 = [groups.index(side + s) for s in ("UpperArm", "Forearm")]
        total = weights[near, b0] + weights[near, b1]
        along = (v[near] - elbow) @ _unit(upper + fore)
        hinge = _ramp(along, -0.072, 0.065)
        strength = 0.91 * _ramp(abs(along), 0.088, 0.055)
        weights[near, b1] += strength * (total * hinge - weights[near, b1])
        weights[near, b0] = total - weights[near, b1]
        # The elbow's hinge defines the front of the biceps even as the arm
        # rotates overhead. The source bones lie lateral to the mesh centre.
        outer = _unit(np.cross(upper, fore)) * sign
        up_front = np.cross(outer, upper) * sign
        low_front = np.cross(outer, fore) * sign
        ids = np.flatnonzero(
            (v[:, 0] * sign > 0.136)
            & (v[:, 2] > 0.84)
            & ((v[:, 2] > 1.295) | (v[:, 0] * sign > 0.194))
        )
        points = v[ids]
        x = points[:, 0] * sign
        u, a, d, outward = _section(
            points,
            shoulder,
            upper,
            outer,
            up_front,
            lambda k: -0.035 + 0.089 * k,
            lambda k: 0.012 - 0.025 * k,
        )
        # Blend into the existing chest at the axillary folds. A vertex at
        # the very top of the cap is driven principally by the clavicle.
        arm = weights[ids, groups.index(side + "UpperArm")]
        domain = (
            _ramp(x, 0.136, 0.195)
            * _ramp(arm, 0.065, 0.38)
            * _ramp(d, 0.102, 0.082)
            * _ramp(u, -0.1, -0.04)
            * _ramp(u, 0.302, 0.252)
        )
        co = np.cos(a)
        lateral = np.clip(co, 0, 1)
        # The three heads converge towards the deltoid tuberosity. The
        # distal end narrows between the long flexor and extensor bellies.
        extent = 0.066 + 0.076 * lateral**0.98
        cap = _ramp(u, -0.08, -0.03) * _ramp(u, extent + 0.024, extent - 0.02)
        cap *= _ramp(co, -0.69, -0.17)
        rear = _ramp(np.sin(a), -0.08, -0.52)
        anterior = _arc(a, 0.98 - 3.2 * u, 0.43)
        posterior = _arc(a, -0.96 + 3.0 * u, 0.48)
        middle = _arc(a, 0.0, 0.45)
        deltoid = _bell(u, 0.011, 0.089) * (0.25 + 0.75 * lateral)
        upper_fold = _bell(u, extent + 0.004, 0.016) * _ramp(co, -0.2, 0.35)
        # Two flexor heads, the small lateral ridge of the brachialis and
        # the two visible heads of the triceps diverge above the elbow.
        flex_arc = _arc(a, 1.33 + 0.90 * u, 0.81)
        ext_arc = _arc(a, -1.02 - 1.12 * u, 1.05)
        flex = _bell(u, 0.160, 0.076) * flex_arc
        ext = _bell(u, 0.147, 0.098) * ext_arc
        line = _arc(a, 1.42 + 0.82 * u, 0.13)
        brachialis = _bell(u, 0.206, 0.054) * _arc(a, 0.43, 0.36)
        outer_head = _bell(u, 0.176, 0.067) * _arc(a, -0.48, 0.39)
        long_head = _bell(u, 0.112, 0.081) * _arc(a, -1.87, 0.43)
        delta = (
            0.0045 * _bell(u, 0.156, 0.143)
            + 0.017 * deltoid
            + cap * (0.008 * anterior + 0.007 * posterior + 0.005 * middle)
            - 0.0026 * upper_fold
            + 0.014 * flex
            + 0.0105 * ext
            - 0.0025 * line * flex
            + 0.007 * brachialis
            + 0.006 * outer_head
            + 0.004 * long_head
        )
        # Bring the centreline closer to the humerus. This lets the final
        # contour turn around the long axis without orbiting the shoulder.
        alignment = 0.016 * _bell(u, 0.080, 0.19)
        sculpted = outward * delta[:, None] + np.outer(alignment, outer)
        v[ids] += sculpted * domain[:, None]
        mask["delts"][ids] = domain * cap * (1 - rear)
        mask["rearDelts"][ids] = domain * cap * rear
        # On an overhead reach the humerus rolls outward. The portion of
        # anterior deltoid crossing the clavicle follows the elevated arm.
        reach = _arc(a, 2.42 + 4.0 * u, 1.07)
        wrap = _bell(u, 0.071, 0.037) * reach
        mask["overhead"][ids] = domain * _ramp(wrap, 0.067, 0.61)
        mask["biceps"][ids] = domain * _ramp(flex, 0.094, 0.735) * (1 - cap)
        mask["triceps"][ids] = (
            domain
            * _ramp(ext + 0.39 * outer_head + 0.26 * long_head, 0.163, 0.51)
            * (1 - cap)
        )
        q, b, distance, radial = _section(
            points,
            elbow,
            fore,
            outer,
            low_front,
            lambda k: -0.014 + 0.046 * k,
            lambda k: 0.001 - 0.02 * k,
        )
        low = (
            _ramp(q, -0.01, 0.038)
            * _ramp(q, 0.274, 0.239)
            * _ramp(distance, 0.076, 0.062)
        )
        radial_flexor = _arc(b, 1.10 + 3.2 * q, 0.45)
        supinator = _arc(b, 0.06 + 3.37 * q, 0.48)
        extensors = _arc(b, -1.12 + 1.96 * q, 0.69)
        muscle = _bell(q, 0.083, 0.085)
        size = 0.0014 + muscle * (
            0.0014 + 0.0042 * radial_flexor + 0.005 * supinator + 0.004 * extensors
        )
        v[ids] += (low * size)[:, None] * radial + np.outer(0.005 * low, outer)
        mask["forearms"][ids] = (
            low
            * _ramp(q, 0.24, 0.122)
            * (0.26 + 0.74 * np.maximum.reduce((supinator, radial_flexor, extensors)))
        )
        # Fingers close around the original handle. The unweighted dorsal
        # tendons run from the wrist to the knuckles on the back of the hand.
        long = _unit(np.asarray(heads[side + "Finger2"]) - wrist)
        across = _unit(
            np.asarray(heads[side + "Finger1"]) - np.asarray(heads[side + "Finger4"])
        )
        dorsal = _unit(np.cross(long, across)) * sign
        if dorsal @ outer < 0:
            dorsal *= -1
        hand = points - wrist
        along = hand @ long
        ramp = (
            _ramp(along, -0.018, 0.009)
            * _ramp(along, 0.093, 0.070)
            * _ramp(hand @ dorsal, 0.002, 0.012)
            * _ramp(np.abs(hand @ across), 0.048, 0.037)
            * weights[ids, groups.index(side + "Hand")]
        )
        tendons = sum(
            _bell(hand @ across, offset * (0.46 + 6.10 * along), 0.004)
            for offset in (-0.031, -0.010, 0.010, 0.031)
        )
        v[ids] += np.outer(ramp * (0.0007 + 0.0012 * tendons), dorsal)
        if "relief" in mask:
            mask["relief"][ids] += (
                domain
                * (
                    0.42 * cap * (anterior + middle + posterior)
                    - 0.50 * upper_fold
                    - 0.86 * line * flex
                    + 0.55 * brachialis
                    + 0.64 * outer_head
                )
                + low
                * muscle
                * (0.61 * supinator + 0.60 * radial_flexor + 0.48 * extensors)
                + 0.46 * ramp * tendons
            )
