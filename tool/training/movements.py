"""Cyclic motion authoring in Blender. Units are metres and seconds."""

import math
from math import cos, pi, sin, sqrt

from mathutils import Matrix, Vector


def point(x, y, z):
    return Vector((x, y, z))


X, Y, Z = point(1, 0, 0), point(0, 1, 0), point(0, 0, 1)
ZERO = point(0, 0, 0)
UPPER, FORE, GRIP, PALM = 0.295, 0.275, 0.060, 0.027


def bend(start, end, pole, a, b):
    """Two-bone IK with a pole vector to choose the elbow or knee side."""
    line = end - start
    d = line.length
    axis = line.normalized()
    perp = (pole - axis * axis.dot(pole)).normalized()
    x = (a * a - b * b + d * d) / (2 * d)
    return start + axis * x + perp * sqrt(max(0, a * a - x * x))


def frame(origin, axis, x=X, stretch=1):
    z = axis.normalized()
    y = z.cross(x)
    if y.length < 0.02:
        y = z.cross(Y)
    y.normalize()
    rotation = Matrix((y.cross(z), y, z)).transposed().to_quaternion()
    return origin, rotation, stretch


class Rig:
    def __init__(self, hip, up=Z, side=X, arm_axis=X):
        self.parts = {}
        self.shoulders = {}
        self.arm_axis = arm_axis
        self.up = up.normalized()
        self.side = side.normalized()
        self.front = self.up.cross(self.side)
        self.hip = hip
        self.add("body", frame(hip, up, side))
        self.add(
            "head", frame(hip + self.up * 0.68 + self.front * 0.018, self.up, side)
        )

    def add(self, name, transform):
        self.parts[name] = transform

    def set_shoulder(self, s, rise=0, forward=0, inward=0):
        self.shoulders[s] = (
            self.hip
            + self.up * (0.478 + rise)
            + self.side * (s * (0.191 - inward))
            + self.front * forward
        )

    def shoulder(self, s):
        if s not in self.shoulders:
            self.set_shoulder(s)
        return self.shoulders[s]

    def leg(self, s, ankle, knee=None, pole=None, tilt=0, turn=0):
        hip = self.hip + self.side * (s * 0.087)
        if knee is None:
            knee = bend(
                hip, ankle, pole if pole is not None else self.front, 0.44, 0.42
            )
        self.add(
            f"thigh{s}", frame(hip, knee - hip, self.side, (knee - hip).length / 0.44)
        )
        self.add(
            f"shin{s}",
            frame(knee, ankle - knee, self.side, (ankle - knee).length / 0.42),
        )
        roll = Matrix.Rotation(turn, 3, "Z") @ Matrix.Rotation(tilt, 3, "X")
        self.add(f"foot{s}", frame(ankle, roll @ Z, roll @ X))

    def arm(self, s, elbow, wrist, palm=None, weight=None, fist=False, hand_axis=None):
        root = self.shoulder(s)
        a = elbow - root
        b = wrist - elbow
        # The shoulder and wrist cross the horizontal during raises. A fixed
        # normal to that movement plane avoids a roll discontinuity.
        ref = self.arm_axis
        self.add(f"upper{s}", frame(root, a, ref, a.length / UPPER))
        self.add(f"fore{s}", frame(elbow, b, ref, b.length / FORE))
        direction = b.normalized() if palm is None else palm.normalized()
        hand_ref = (ref if hand_axis is None else hand_axis) * (-s)
        grip = wrist + direction * GRIP
        if weight is not None or fist:
            self.add(f"fist{s}", frame(grip, direction, hand_ref))
            if weight is not None:
                self.add(
                    f"bar{s}", frame(grip, weight, Z if abs(weight.z) < 0.7 else X)
                )
        else:
            self.add(f"hand{s}", frame(wrist, direction, hand_ref))

    def reach(self, s, wrist, pole, **kwargs):
        self.arm(s, bend(self.shoulder(s), wrist, pole, UPPER, FORE), wrist, **kwargs)

    def swing_arm(self, s, upper, lower, **kwargs):
        e = self.shoulder(s) + upper.normalized() * UPPER
        self.arm(s, e, e + lower.normalized() * FORE, **kwargs)


def swing(t):
    return 0.5 - 0.5 * cos(2 * pi * t)


def smooth(t):
    x = max(0, min(1, t))
    return x * x * (3 - 2 * x)


def _pulse(t, start, peak, end):
    return smooth((t - start) / (peak - start)) * smooth((end - t) / (end - peak))


def _athlete(hip, lean, yaw=0, arm_axis=X):
    side = point(cos(yaw), sin(yaw), 0)
    up = Z * cos(lean) + Z.cross(side) * sin(lean)
    r = Rig(hip, up, side, arm_axis)
    # The eyes stay ahead as the chest turns or inclines.
    gaze = point(0, sin(0.38 * lean), cos(0.38 * lean))
    neck = hip + up * 0.59 + r.front * 0.018
    r.add("head", frame(neck + gaze * 0.09, gaze))
    return r


def _toe_roll(angle):
    # Support envelope of the actual shoe from sole to toe, measured in
    # the yawed ankle frame. Follow its rolling arc with 1 mm clearance.
    c, s = cos(angle), sin(angle)
    return 0.181 * (1 - c) + 0.091 * s, 0.001 + max(
        0.0940 * c + 0.1088 * s,
        0.0927 * c + 0.1435 * s,
        0.0913 * c + 0.1561 * s,
        0.0890 * c + 0.1679 * s,
        0.0861 * c + 0.1784 * s,
        0.0839 * c + 0.1840 * s,
        0.0807 * c + 0.1886 * s,
        0.0781 * c + 0.1911 * s,
    )


# CMU Motion Capture Database, subject 22 trial 16, http://mocap.cs.cmu.edu/
# BVH conversion by Bruce Hahne, una-dinosauria/cmu-mocap@09a07f54,
# data/022/22_16.bvh. World-space joint positions from FK at 120 Hz,
# frames 115..243 every eighth frame (frame 0 = T pose). Mirror and
# average left/right, merge endpoint samples, then round. Each row gives
# upper/forearm angles from down in the frontal plane (degrees) and their
# forward unit-vector component (%), ankle half-span, ankle Z and hip Z (mm).
_JACK = (
    (-6, -6, 9, 35, 36, 71, 859),
    (4, -2, 28, 30, 35, 72, 894),
    (23, -1, 51, 27, 60, 120, 1000),
    (46, -1, 78, 25, 110, 175, 1072),
    (71, -1, 109, 28, 187, 212, 1103),
    (91, 4, 146, 24, 279, 208, 1089),
    (111, 13, 185, 16, 363, 170, 1034),
    (130, 15, 218, 4, 418, 108, 935),
    (139, 13, 235, -6, 409, 61, 852),
    (128, 12, 217, -3, 409, 65, 865),
    (103, 3, 178, 17, 386, 119, 964),
    (77, -8, 132, 35, 322, 165, 1048),
    (56, -14, 95, 40, 217, 192, 1087),
    (33, -13, 65, 38, 121, 193, 1077),
    (13, -11, 39, 37, 63, 154, 1023),
    (-4, -5, 17, 38, 51, 102, 931),
)


def _jack_sample(t):
    # Periodic Catmull-Rom, including the end-to-start tangent.
    u = (t % 1) * len(_JACK)
    i = int(u)
    u -= i
    keys = [_JACK[(i + j) % len(_JACK)] for j in (-1, 0, 1, 2)]
    return tuple(
        b
        + 0.5
        * u
        * (c - a + u * (2 * a - 5 * b + 4 * c - d + u * (3 * (b - c) + d - a)))
        for a, b, c, d in zip(*keys)
    )


def jumping_jacks(t):
    th, forward, fore, reach, width, foot, height = _jack_sample(t)
    # Lock the shoes during each landing and fit the measured vertical
    # displacement to this athlete's inseam and shoe height.
    spread = min(1, max(0, (width - 51) / 354))
    stance = 0.071 + 0.32 * spread
    pitch = 0.36 * smooth((foot - 72) / 83)
    roll, sole = _toe_roll(pitch)
    clearance = max(0, foot - 132) * 0.001
    ankle_z = sole + clearance
    extension = sqrt(0.854**2 - (stance - 0.087) ** 2)
    compression = 0.061 * (1 - smooth((height - 855) / 154))
    hip = point(0, roll - compression * 0.68, ankle_z + extension - compression)
    r = _athlete(hip, 1.18 * compression, arm_axis=Y)

    # Open the bottom of the sweep around the ribs. The source's wrists
    # approach each other overhead, leaving space for the longer fingers.
    # Keep the measured lift and phase lag while opening the elbow in
    # the wide demonstration arc. The captured fast jack folds past 90°.
    arc = (fore - th) * smooth((th - 8) / 75)
    th += 0.26 * arc
    fore -= 0.23 * arc
    lift = smooth((th - 25) / 114)
    th = math.radians(th + 16 * (1 - smooth((th + 6) / 85)))
    fore = math.radians(fore - 3.5 * lift)
    for s in (-1, 1):
        side = X * s
        r.leg(
            s,
            point(s * stance, roll, ankle_z),
            pole=Y + side * (0.25 * spread),
            tilt=-pitch,
        )
        r.set_shoulder(s, 0.043 * lift, 0.016 * lift, 0.015 * lift)
        upper = side * sin(th) - Z * cos(th) + Y * (forward * 0.01)
        lower = side * sin(fore) - Z * cos(fore) + Y * (reach * 0.01)
        palm = lower + (side * cos(fore) + Z * sin(fore)) * (0.06 - 0.17 * lift)
        r.swing_arm(s, upper, lower, palm=palm, hand_axis=-s * Y)
    return r


def squat_cycle(t, jump):
    if jump:
        # Match the velocity of the hips to the ballistic arc at toe-off
        # and touchdown, with a deeper load before take-off than on landing.
        start, stop = 0.51, 0.67
        duration = CLIPS["squatJump"]
        speed = 4.905 * (stop - start) * duration
        if t < start:
            u = smooth(t / 0.31)
            v = max(0, (t - 0.31) / (start - 0.31))
            load = 0.71 * u * (1 - smooth(v)) + (
                start - 0.31
            ) * duration * speed / 0.355 * v * v * (1 - v)
        elif t <= stop:
            load = 0
        else:
            v = max(0, (0.79 - t) / (0.79 - stop))
            load = 0.48 * (1 - smooth(v)) * (1 - smooth((t - 0.79) / 0.20))
            load += (0.79 - stop) * duration * speed / 0.355 * v * v * (1 - v)
        pitch = 0.42 * smooth((t - 0.428) / 0.082) * (1 - smooth((t - stop) / 0.085))
        flight = 4.905 * duration**2 * max(0, (t - start) * (stop - t))
        sweep = -0.75 * smooth(t / 0.287) + 3.19 * smooth((t - 0.287) / 0.28)
        sweep -= 2.44 * smooth((t - 0.567) / 0.395)
        sweep += 0.19 * _pulse(t, 0.68, 0.80, 0.97)
        flex = 0.25 + 0.37 * _pulse(t, 0.26, 0.411, 0.59)
    else:
        load = _pulse(t, 0, 0.535, 0.97)
        pitch = flight = 0
        sweep = 1.31 * _pulse(t, 0.015, 0.501, 0.96)
        flex = 0.18 + 0.17 * _pulse(t, 0.05, 0.34, 0.88)
    roll, sole = _toe_roll(pitch)
    ankle_z = sole + flight
    hip = point(0, roll - 0.255 * load, ankle_z + 0.846 - 0.355 * load)
    r = _athlete(hip, 0.55 * load)
    opening = smooth(sweep / 1.28)
    for s in (-1, 1):
        side = X * s
        turn = -s * 0.12
        ankle = point(s * 0.204 - roll * sin(turn), roll * cos(turn), ankle_z)
        r.leg(s, ankle, pole=Y + side * 0.19, tilt=-pitch, turn=turn)
        r.set_shoulder(
            s, 0.031 * smooth((sweep - 0.9) / 1.5), 0.025 * opening, 0.011 * opening
        )
        upper = point(s * 0.15, sin(sweep), -cos(sweep))
        fore = sweep + flex
        lower = point(s * (0.09 - 0.24 * opening), sin(fore), -cos(fore))
        thumb = X.cross(lower).lerp(-side, opening * (0.18 if jump else 0.77))
        r.swing_arm(s, upper, lower, hand_axis=-s * thumb)
    return r


def steps_in_place(t, run):
    stride = sin(2 * pi * t)
    # Marching has double support. Running has a short flight on each exchange.
    shift = -(0.045 if run else 0.092) * stride
    support = swing(2 * t)
    if run:
        # Two short flights per step cycle. Keep the pelvis continuous
        # through both toe contacts, including its vertical velocity.
        height = 0.921 + 0.055 * (1 - support) ** 2
    else:
        height = 0.923 + 0.021 * support
    r = _athlete(point(shift, 0, height), 0.066 if run else 0.022, -0.10 * stride)
    for s in (-1, 1):
        phase = (t + (0.5 if s < 0 else 0) + (0.075 if run else 0)) % 1
        if run:
            lift = _pulse(phase, 0, 0.324, 0.65)
            y = -0.116 * _pulse(phase, 0, 0.128, 0.285)
            y += 0.301 * _pulse(phase, 0.11, 0.37, 0.65)
            # Run on the balls of the feet. The heel gives a little on
            # contact, so the support knee never snaps into lockout.
            rocker = 0.18 * (1 - support) ** 2
            pitch = 0.47 * _pulse(phase, 0, 0.127, 0.343) + 0.14 * lift
            pitch += rocker * (1 - lift)
            y += _toe_roll(rocker)[0] * (1 - lift)
            clearance = 0.408 * lift
        else:
            lift = _pulse(phase, 0.026, 0.25, 0.475)
            y = -0.055 * _pulse(phase, 0.026, 0.11, 0.215)
            y += 0.239 * _pulse(phase, 0.085, 0.28, 0.475)
            pitch = 0.31 * _pulse(phase, 0.026, 0.12, 0.265) + 0.08 * lift
            clearance = 0.171 * lift
        _, sole = _toe_roll(pitch)
        r.leg(s, point(s * 0.115, y, sole + clearance), pole=Y, tilt=-pitch)
        pump = -s * sin(2 * pi * (t + 0.014))
        trail = -s * sin(2 * pi * (t - 0.021))
        th = -0.125 + (0.81 if run else 0.47) * pump
        fore = th + (1.51 if run else 1.07) + (0.25 if run else 0.31) * trail
        r.set_shoulder(s, 0.006 * pump, 0.018 * pump)
        upper = point(s * 0.14, sin(th), -cos(th))
        lower = point(-s * (0.108 + 0.17 * trail), sin(fore), -cos(fore))
        r.swing_arm(s, upper, lower, fist=run, hand_axis=-s * X.cross(lower))
    return r


def bodyweight_lunge(t, lateral):
    phase, moving = (2 * t) % 1, 1 if t < 0.5 else -1
    load = _pulse(phase, 0.095, 0.52, 0.885)
    if lateral:
        # Unweight the stepping foot first. The hips follow the foot
        # outward and return to the supporting leg before the foot closes.
        stride = smooth((phase - 0.083) / 0.235) * smooth((0.923 - phase) / 0.222)
        clearance = 0.072 * swing(stride)
        weight = _pulse(phase, 0, 0.115, 0.29) + _pulse(phase, 0.72, 0.878, 1)
        shift = 0.497 * load - 0.075 * weight
        depth = -0.19 * load
        # Soften both knees as the stance widens, extending the trailing
        # leg once the weight is over the outside heel.
        height = 0.937 - 0.26 * load - 0.145 * load * (1 - load) - 0.021 * weight
        lean = 0.435 * load
    else:
        stride = smooth((phase - 0.03) / 0.285) * smooth((0.965 - phase) / 0.265)
        clearance = 0.082 * swing(stride)
        shift = -0.058 * _pulse(phase, 0, 0.21, 0.485)
        shift -= 0.058 * _pulse(phase, 0.53, 0.81, 1)
        depth = -0.114 * stride - 0.201 * load
        height = 0.944 - 0.13 * stride - 0.268 * load
        lean = 0.185 * load + 0.05 * stride
    r = _athlete(point(moving * shift, depth, height), lean)
    for s in (-1, 1):
        side = X * s
        step = stride if s == moving else 0
        lift = clearance if s == moving else 0
        if lateral:
            ankle = point(s * (0.188 + 0.50 * step), 0, 0.095 + lift)
            r.leg(s, ankle, pole=Y + side * (0.15 * step))
        else:
            pitch = 1.056 * step
            _, sole = _toe_roll(pitch)
            r.leg(s, point(s * 0.132, -0.834 * step, sole + lift), pole=Y, tilt=-pitch)
        gather = _pulse(phase, 0.01, 0.41, 0.98)
        r.set_shoulder(s, 0, 0.012 * gather)
        wrist = r.shoulder(s) - side * (0.076 + 0.014 * gather)
        wrist += Y * (0.242 + 0.037 * load) - Z * (0.154 - 0.103 * gather)
        r.reach(s, wrist, side * 0.33 - Z, fist=True, hand_axis=-s * Z)
    return r


def calf_raise(t):
    lift = smooth(t / 0.375) * smooth((0.985 - t) / 0.475)
    pitch = 0.78 * lift
    roll, sole = _toe_roll(pitch)
    r = _athlete(point(0, roll + 0.036 * lift, sole + 0.854), 0.031 * lift)
    for s in (-1, 1):
        r.leg(s, point(0.123 * s, roll, sole), pole=Y, tilt=-pitch)
        upper = point(s * 0.14, -0.135 - 0.055 * lift, -1)
        lower = point(s * 0.055, 0.19 - 0.025 * lift, -1)
        r.swing_arm(s, upper, lower, hand_axis=-s * Y)
    return r


def loaded_rep(t, peak):
    """Spend longer lowering the load, with a brief pause at the turn."""
    return smooth(t / (peak - 0.02)) * smooth((1 - t) / (0.98 - peak))


def dumbbell(r, s, elbow, forearm, axis):
    # Keep the handle across the palm, perpendicular to a straight wrist.
    direction = forearm.normalized()
    handle = (axis - direction * direction.dot(axis)).normalized()
    r.arm(s, elbow, elbow + direction * FORE, weight=handle, hand_axis=handle)


def standing_weights(kind, t):
    squat = kind == "gobletSquat"
    hinge = kind in ("dumbbellDeadlift", "dumbbellRow", "reverseFly")
    lunge = kind == "dumbbellReverseLunge"
    lowering = squat or kind in ("dumbbellDeadlift", "tricepsExtension")
    wave = loaded_rep(t, 0.56 if lowering else 0.43)
    height, depth, shift, lean = 0.948, 0, 0, 0
    if squat:
        depth, lean, height = -0.239 * wave, 0.44 * wave, 0.945 - 0.393 * wave
    elif lunge:
        alt = 1 if t < 0.5 else -1
        phase = (2 * t) % 1
        stride = smooth((phase - 0.035) / 0.306) * smooth((0.965 - phase) / 0.295)
        load = smooth((phase - 0.081) / 0.428) * smooth((0.91 - phase) / 0.358)
        # Transfer weight before the step, then sink between the feet. The
        # lead shin is nearly upright at depth and the rear heel stays raised.
        depth = -0.149 * stride - 0.24 * load
        lean = 0.056 * stride + 0.102 * load
        height = 0.948 - 0.125 * stride - 0.282 * load
        shift = -0.054 * alt * smooth(phase / 0.21) * smooth((1 - phase) / 0.21)
        shift *= 1 - 0.69 * load
    elif hinge:
        h = wave if kind == "dumbbellDeadlift" else 1
        height, depth, lean = (
            0.948 - 0.114 * h,
            -0.273 * h,
            (1.14 if kind != "dumbbellDeadlift" else 1.24) * h,
        )
    frontal = kind in ("lateralRaise", "reverseFly", "shoulderPress")
    r = Rig(
        point(shift, depth, height),
        point(0, sin(lean), cos(lean)),
        arm_axis=Y if frontal else X,
    )
    for s in (-1, 1):
        a = r.shoulder(s)
        side = X * s
        tilt = 0
        ankle = point(s * 0.123, 0, 0.095)
        pole = Y
        if squat:
            ankle.x = s * 0.204
            pole = Y + side * 0.22
        elif lunge:
            ankle.x = 0.132 * s
            if s == alt:
                # The back foot settles on the toe before the lowest point.
                tilt = -1.05 * stride
                ankle.y = -0.887 * stride
                _, sole = _toe_roll(-tilt)
                ankle.z = sole + 0.059 * swing(stride)
        r.leg(s, ankle, pole=pole, tilt=tilt, turn=-s * 0.12 if squat else 0)

        if squat:
            center = r.hip + r.up * 0.478 + point(0, 0.251, -0.094)
            grip = center + side * 0.046 + Z * 0.043
            e = bend(a, grip, -Z + side * 0.28, UPPER, FORE + GRIP)
            r.arm(s, e, e.lerp(grip, FORE / (FORE + GRIP)), fist=True, hand_axis=s * Y)
            if s == 1:
                r.add("bar0", frame(center, Z))
        elif kind == "dumbbellDeadlift":
            track = 0.229 - 0.042 * wave + 0.028 * sin(pi * wave)
            reach = (track - a.y) / (UPPER + FORE + GRIP)
            direction = point(0.048 * s, reach, -sqrt(1 - reach**2 - 0.048**2))
            e = a + direction * UPPER
            dumbbell(r, s, e, direction, X)
        elif kind == "dumbbellReverseLunge":
            direction = point(0.156 * s, 0.015 - 0.032 * load, -1).normalized()
            e = a + direction * UPPER
            dumbbell(r, s, e, direction, -s * Y)
        elif kind == "dumbbellRow":
            r.set_shoulder(s, 0, -0.034 * wave + 0.013, 0.008 * wave)
            angle = 0.08 + 1.80 * wave
            pull = point(s * (0.16 + 0.14 * wave), -sin(angle), -cos(angle))
            e = r.shoulder(s) + pull.normalized() * UPPER
            dumbbell(r, s, e, point(s * 0.046, 0.052 + 0.155 * wave, -1), -s * Y)
        elif kind == "shoulderPress":
            # Start beside the shoulders, then elevate the shoulder blades
            # as the elbows pass horizontal. Keep a little space overhead.
            rise = smooth((wave - 0.18) / 0.82)
            r.set_shoulder(s, 0.042 * rise, 0.018 * (1 - wave), 0.012 * rise)
            angle = 0.835 + 2.155 * wave
            plane = (side + Y * (0.74 - 0.46 * wave)).normalized()
            e = r.shoulder(s) + (plane * sin(angle) - Z * cos(angle)) * UPPER
            inward = 0.23 * sin(pi * wave) + 0.085 * wave
            axis = X - Y * (s * (0.52 - 0.36 * wave))
            dumbbell(r, s, e, Z - plane * inward, axis)
        elif kind in ("lateralRaise", "reverseFly"):
            # Pull back with the elbows on the fly, keeping the hands a
            # little in front. Raise in the scapular plane when upright.
            r.set_shoulder(
                s, 0.004 * wave, 0.018 - 0.044 * wave if hinge else 0.01 * wave
            )
            angle = 0.17 + 1.45 * wave if hinge else 0.194 + 1.346 * wave
            plane = (side + Y * (-0.13 if hinge else 0.205)).normalized()
            e = r.shoulder(s) + (plane * sin(angle) - Z * cos(angle)) * UPPER
            drop = 0.17 if hinge else 0.105
            fore = plane * sin(angle - drop) - Z * cos(angle - drop)
            fore += Y * ((0.26 + 0.15 * wave) if hinge else 0.205 - 0.06 * wave)
            dumbbell(r, s, e, fore, -s * Y)
        elif kind == "bicepsCurl":
            # A modest carrying angle clears the inside plates past the
            # thighs. Supinate into the curl without swinging the upper arms.
            e = a + point(s * 0.125, 0.105 + 0.073 * wave, -1).normalized() * UPPER
            angle = 0.34 + 2.215 * wave
            fore = point(s * (0.137 - 0.221 * wave), sin(angle), -cos(angle))
            axis = -X + s * Y * (0.59 - 0.48 * smooth(wave / 0.49))
            dumbbell(r, s, e, fore, axis)
        elif kind == "tricepsExtension":
            r.set_shoulder(s, 0.041, 0.014, 0.015)
            e = r.shoulder(s) + point(-s * 0.049, -0.091, 1).normalized() * UPPER
            angle = 0.16 + 2.045 * wave
            # Keep both hands cupped under the same end plate. The width
            # across the two hands remains constant throughout the lift.
            span = sqrt((FORE + GRIP) ** 2 - (abs(e.x) - 0.045) ** 2)
            grip = point(s * 0.045, e.y - span * sin(angle), e.z + span * cos(angle))
            r.arm(
                s,
                e,
                e.lerp(grip, FORE / (FORE + GRIP)),
                fist=True,
                hand_axis=-s * X.cross(grip - e),
            )
            if s == 1:
                center = point(0, grip.y, grip.z - 0.045)
                r.add("bar0", frame(center, Z))
    return r


def standing(kind, t):
    if kind == "jumpingJacks":
        return jumping_jacks(t)
    if kind in ("squat", "squatJump"):
        return squat_cycle(t, kind == "squatJump")
    if kind in ("marchInPlace", "highKnees"):
        return steps_in_place(t, kind == "highKnees")
    if kind in ("reverseLunge", "lateralLunge"):
        return bodyweight_lunge(t, kind == "lateralLunge")
    if kind == "calfRaise":
        return calf_raise(t)
    return standing_weights(kind, t)


# Contact points are joint centres, offset from the landing surface by
# the thickness of the open palm and the sole-to-ankle distance.
_PALM_CENTRE = PALM + 0.009
_TOE_ANCHOR = 0.194


def _effort(t, peak, release, finish):
    """Ease into the action, hold, then control the return."""
    return smooth(t / peak) * (1 - smooth((t - release) / (finish - release)))


def supine(kind, t):
    bridge = kind in ("gluteBridge", "singleLegBridge")
    bug = kind == "deadBug"
    # Place the planted heel under the knee at full hip extension.
    angle = 0.428 * _effort(t, 0.36, 0.52, 0.98) if bridge else 0
    up = point(0, -cos(angle), -sin(angle))
    pivot = point(0, -0.478, 0.141)
    r = Rig(pivot - up * 0.478, up)
    r.add("head", frame(point(0, -0.677, 0.129), -Y))
    reach = _effort((2 * t) % 1, 0.43, 0.54, 0.97) if bug else 0
    for s in (-1, 1):
        a = r.shoulder(s)
        side = X * s
        h = r.hip + side * 0.087
        if bug or (s == 1 and kind == "singleLegBridge"):
            ext = reach if (s == 1) == (t < 0.5) else 0
            thigh = 1.41 * ext if bug else 0.19 - 0.60 * angle
            shin = 0.08 * ext if bug else 0.16 - 0.46 * angle
            k = h + point(0, 0.44 * sin(thigh), 0.44 * cos(thigh))
            r.leg(
                s,
                k + point(0, 0.42 * cos(shin), -0.42 * sin(shin)),
                knee=k,
                tilt=pi / 2 - shin - 0.18 * ext,
            )
        elif bridge:
            r.leg(s, point(0.119 * s, 0.358, 0.095), pole=Z + side * 0.04)
        else:
            r.leg(s, point(0.124 * s, 0.661, 0.095), pole=Z)
        if bridge:
            e = a + point(s * 0.073, sqrt(UPPER**2 - 0.073**2 - 0.079**2), -0.079)
            dz = _PALM_CENTRE - e.z
            r.arm(
                s, e, e + point(s * 0.038, sqrt(FORE**2 - 0.038**2 - dz**2), dz), palm=Y
            )
        elif bug:
            ext = reach if (s == 1) != (t < 0.5) else 0
            r.set_shoulder(s, 0.023 * ext, 0.012 * (1 - ext))
            theta = 1.642 * ext + 0.074
            lower = theta - 0.146 - 0.122 * sin(pi * ext)
            r.swing_arm(
                s,
                point(s * 0.035, -sin(theta), cos(theta)),
                point(-s * 0.018, -sin(lower), cos(lower)),
                hand_axis=-s * X.cross(point(0, -sin(lower), cos(lower))),
            )
        else:
            # Vertical forearms throughout. Keep the weights separated at
            # the top and let the upper arms settle gently on the floor.
            angle = 0.057 + 1.862 * loaded_rep(t, 0.56)
            plane = (side * 0.74 + Y * 0.67).normalized()
            e = a + (plane * sin(angle) + Z * cos(angle)) * UPPER
            dumbbell(r, s, e, Z, X - Y * (s * 0.59))
    return r


def _forearm_plank(t):
    # Pivot on the elbows and toe tips while lifting both knees off the mat.
    hold = _effort(t, 0.22, 0.77, 0.97)
    shoulder = point(0, 0.478, 0.346 + 0.004 * swing(t))
    entry = math.asin((shoulder.z - 0.059) / 0.918)
    brace = math.asin((shoulder.z - _TOE_ANCHOR) / 1.338)
    angle = entry + (brace - entry) * hold
    up = point(0, cos(angle), sin(angle))
    r = Rig(shoulder - up * 0.478, up)
    for s in (-1, 1):
        k = r.hip + X * (0.087 * s) - up * 0.44
        toe = point(k.x, -0.919, 0)
        ankle = bend(k, toe, Z, 0.42, math.hypot(_TOE_ANCHOR, 0.068))
        tilt = math.atan2(toe.z - ankle.z, toe.y - ankle.y) + math.atan2(
            0.068, _TOE_ANCHOR
        )
        r.leg(s, ankle, knee=k, tilt=tilt)
        e = point(r.shoulder(s).x, shoulder.y, 0.053)
        dz = _PALM_CENTRE - e.z
        r.arm(s, e, e + point(0, sqrt(FORE**2 - dz**2), dz), palm=Y)
    return r


def prone(kind, t):
    if kind == "forearmPlank":
        return _forearm_plank(t)
    alt = 1 if t < 0.5 else -1
    knee = kind == "kneePushUp"
    push = kind == "pushUp" or knee
    taps = kind == "shoulderTaps"
    climb = kind == "mountainClimbers"
    work = _effort(t, 0.51, 0.56, 0.94) if push else 0
    tap = _effort((2 * t) % 1, 0.44, 0.54, 0.96) if taps else 0
    drive = swing(2 * t) if climb else 0
    shoulder_z = 0.588 - (0.318 if knee else 0.377) * work
    anchor = point(0, -0.44 if knee else -0.85, 0.068 if knee else _TOE_ANCHOR)
    width = 0.226 if taps else 0.102
    # Account for the wide stance during taps, then transfer weight to the
    # planted hand. A small hip lift clears the moving knee during climbers.
    span = sqrt((0.44 if knee else 0.86) ** 2 - (width - 0.087) ** 2)
    slope = math.asin((shoulder_z - anchor.z) / (span + 0.478))
    slope += 0.055 * sin(pi * drive) ** 2 + 0.012 * drive
    hip = anchor + point(-0.027 * alt * tap, span * cos(slope), span * sin(slope))
    pitch = math.asin((shoulder_z - hip.z) / 0.478)
    r = Rig(hip, point(0, cos(pitch), sin(pitch)), arm_axis=Y if taps else X)
    for s in (-1, 1):
        side = X * s
        root = hip + side * 0.087
        support = anchor + side * width
        if knee:
            ankle = support + point(s * 0.01, -0.382, 0.174)
            r.leg(s, ankle, knee=support, tilt=-2.27)
        elif climb and s == alt:
            # Follow an arc just outside the ribcage, then reach back to
            # exactly the same ankle and knee as the straight support leg.
            thigh = slope + 2.26 * drive
            flare = 0.40 * sin(pi * drive)
            axis = point(s * sin(flare), 0, -cos(flare))
            k = root + (axis * sin(thigh) - Y * cos(thigh)) * (span * 0.44 / 0.86)
            k.x += s * (width - 0.087) * 0.44 / 0.86
            dz = _TOE_ANCHOR + 0.081 * drive - k.z
            ankle = point(support.x + 0.07 * s * sin(pi * drive), 0, k.z + dz)
            ankle.y = k.y - sqrt(0.42**2 - dz**2 - (ankle.x - k.x) ** 2)
            r.leg(s, ankle, knee=k, tilt=-pi / 2 - 0.24 * drive)
        else:
            r.leg(s, support, knee=root.lerp(support, 0.44 / 0.86), tilt=-pi / 2)
        base = point(
            s * (0.261 if push else 0.198),
            (0.272 if knee else 0.392) if push else 0.419,
            _PALM_CENTRE,
        )
        lift = tap if s == alt else 0
        arc = sin(pi * lift)
        # Sweep around the planted arm, fingertips up to the far deltoid.
        target = base.lerp(r.shoulder(-s) + point(0.130 * s, 0.080, -0.132), lift)
        target += point(0.035 * s, 0.017, 0.029) * arc
        palm = point(-s * lift, 1 - 0.88 * lift, lift + 0.08 * arc)
        r.reach(
            s,
            target,
            side * 0.62 - Y - Z * (2.5 * lift),
            palm=palm,
            hand_axis=palm.cross(Z),
        )
    return r


def kneeling(kind, t):
    if kind == "proneWRaise":
        lift = _effort(t, 0.39, 0.55, 0.98)
        r = Rig(point(0, 0, 0.160), Y)
        for s in (-1, 1):
            k = point(s * 0.104, -0.436, 0.078)
            r.leg(s, k + point(0.026 * s, -0.419, -0.006), knee=k, tilt=-2.485)
            # Pull the shoulder blades together without lifting the chin.
            r.set_shoulder(s, 0, -0.014 * lift)
            dy, dz = -0.157 - 0.021 * lift, -0.094 + 0.081 * lift
            dx = sqrt(UPPER**2 - dy**2 - dz**2)
            e = r.shoulder(s) + point(s * dx, dy, dz)
            dz = -0.030 + 0.034 * lift
            wrist = e + point(0.145 * s, sqrt(FORE**2 - 0.145**2 - dz**2), dz)
            palm = point(s * 0.60, 0.80, 0)
            r.arm(s, e, wrist, palm=palm, hand_axis=palm.cross(Z))
        return r
    r = Rig(point(0, 0, 0.498), point(0, 1, 0.223))
    ext = _effort((2 * t) % 1, 0.39, 0.56, 0.96)
    for s in (-1, 1):
        leg = (s == 1) == (t < 0.5)
        swing_leg = 1.55 * ext if leg else 0
        h = r.hip + X * (s * 0.087)
        k = h + point(0.021 * s, -0.4395 * sin(swing_leg), -0.4395 * cos(swing_leg))
        ankle = k + point(0, -0.4195, 0.011)
        # Untuck the toes. The instep rests on the mat, then follows the heel.
        r.leg(s, ankle, knee=k, tilt=-2.50 + (0.44 * ext**2 if leg else 0))
        lift = 0 if leg else ext
        r.set_shoulder(s, 0.026 * lift)
        theta = 1.67 * lift - 0.117
        lower = theta + 0.223 + 0.30 * sin(pi * lift)
        palm = point(0, 1, -0.42 * sin(pi * lift))
        r.swing_arm(
            s,
            point(s * 0.047, sin(theta), -cos(theta)),
            point(-s * 0.05, sin(lower), -cos(lower)),
            palm=palm,
        )
    return r


def wall(t):
    angle = 0.132 + 0.267 * _effort(t, 0.5, 0.56, 0.94)
    axis = point(0, sin(angle), cos(angle))
    r = Rig(point(0, 0, 0.095) + axis * 0.86, axis)
    for s in (-1, 1):
        ankle = point(0.115 * s, 0, 0.095)
        hip = r.hip + X * (s * 0.087)
        r.leg(s, ankle, knee=ankle.lerp(hip, 0.42 / 0.86))
        # Palms touch the wall at y=0.755. Keep the forearms on this side.
        r.reach(
            s,
            point(s * 0.22, 0.755 - _PALM_CENTRE, 1.31),
            point(s * 0.44, 0, -1),
            palm=Z,
        )
    return r


def lateral_hold(t):
    hold = _effort(t, 0.23, 0.75, 0.98)
    # Stack the shoes on their outer edges. The bottom shoulder stays
    # directly above the elbow as the trunk and legs come into line.
    foot_angle = 0.31
    foot_up = point(0, cos(foot_angle), sin(foot_angle))
    foot_side = point(0, -sin(foot_angle), cos(foot_angle))
    base = point(0, -0.84, 0.137)
    shoulder_z = 0.348 + 0.004 * swing(t)
    line = math.asin((shoulder_z - base.z) / math.hypot(1.338, 0.191)) + math.atan2(
        0.191, 1.338
    )
    rise = 0.039 + (0.86 * sin(line) - 0.039) * hold
    angle = math.asin((shoulder_z - base.z - rise) / math.hypot(0.478, 0.191))
    angle += math.atan2(0.191, 0.478)
    up = point(0, cos(angle), sin(angle))
    side = point(0, -sin(angle), cos(angle))
    span = 0.85 + 0.01 * hold
    h = base + point(0, sqrt(span**2 - rise**2), rise)
    r = Rig(h, up, side)
    for s in (-1, 1):
        ankle = base + foot_side * (0.044 * s) - Y * (0.024 * s)
        knee = (h + side * (s * 0.087)).lerp(ankle, 0.44 / 0.86)
        knee += point(0.072, 0, 0.010 if s > 0 else 0) * (1 - hold)
        r.leg(s, ankle, knee=knee)
        r.add(f"foot{s}", frame(ankle, foot_up, foot_side))
        if s < 0:
            e = point(0, 0.49, 0.055)
            dz = _PALM_CENTRE - e.z
            r.arm(
                s,
                e,
                e + point(sqrt(FORE**2 - dz**2), 0, dz),
                palm=X,
                hand_axis=-Y,
            )
        else:
            # Rest the upper hand along the thigh as the pelvis rises.
            along = (knee - h - side * 0.087).normalized()
            wrist = h + side * (0.223 - 0.016 * hold) + X * 0.045
            wrist += along * (0.067 + 0.009 * hold)
            palm = along + X * 0.292 - along.cross(X).normalized() * 0.121
            pole = -X + side * (0.25 * hold - 0.31)
            r.reach(s, wrist, pole, palm=palm, hand_axis=-X)
    return r


def pose(name, t):
    if name in ("gluteBridge", "singleLegBridge", "dumbbellFloorPress", "deadBug"):
        return supine(name, t)
    if name in (
        "kneePushUp",
        "pushUp",
        "forearmPlank",
        "shoulderTaps",
        "mountainClimbers",
    ):
        return prone(name, t)
    if name in ("proneWRaise", "birdDog"):
        return kneeling(name, t)
    if name == "wallPushUp":
        return wall(t)
    if name == "sidePlank":
        return lateral_hold(t)
    return standing(name, t)


# Cycle lengths in seconds, in the order of the thumbnail grid.
CLIPS = {
    "marchInPlace": 1.46,
    "jumpingJacks": 128 / 120,
    "highKnees": 0.98,
    "squat": 3.4,
    "reverseLunge": 5.8,
    "lateralLunge": 6,
    "calfRaise": 3,
    "gluteBridge": 3.6,
    "singleLegBridge": 3.6,
    "wallPushUp": 3.6,
    "kneePushUp": 3,
    "pushUp": 3,
    "proneWRaise": 3.5,
    "birdDog": 6.4,
    "deadBug": 6.2,
    "forearmPlank": 4.6,
    "sidePlank": 5,
    "shoulderTaps": 4.2,
    "mountainClimbers": 2.4,
    "squatJump": 2.2,
    "gobletSquat": 3.6,
    "dumbbellDeadlift": 4.0,
    "dumbbellReverseLunge": 5.8,
    "dumbbellRow": 3.5,
    "dumbbellFloorPress": 3.8,
    "shoulderPress": 3.4,
    "lateralRaise": 3.5,
    "bicepsCurl": 3.4,
    "tricepsExtension": 3.6,
    "reverseFly": 3.6,
}
