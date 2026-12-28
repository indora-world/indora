# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Measures the clothes on a rider model: where every point lies on the cut.

Used by make_rider_masks.py. The jerseys and shorts are modelled with real hems, so
the borders are not read from the painted texture (blurred and up to a centimetre
off) but from the creases of the mesh. For every vertex this gives distances along
the cloth, in metres, which actor.gdshader turns into hems, seams and patterns:

  torso   u from the centre line round to the side, v up from the hem (below: shorts)
  arm     u round from the outside, v up from the cuff; from `wrist` down it is glove
  leg     u round from the outside (goes on up the side of the body), v up from the leg band; from `sock` down it is sock
  collar  how far below the edge of the collar
  front   > 0 where the surface faces forwards

u and v follow the surface: each is the field whose slope is closest to 1 along the
cloth (a least squares problem on the mesh), so a pattern keeps its size over chest,
shoulder and hip instead of being stretched like a projection.
"""
import heapq

import numpy as np

UP = np.array([0.0, 1.0, 0.0])
# Where the sleeve is set in: |x| at the armpit and at the top of the shoulder.
ARMHOLE = {"man": dict(pit=(0.158, 1.262), top=(0.166, 1.42)),
           "woman": dict(pit=(0.133, 1.205), top=(0.139, 1.345))}


def armhole(name, p):
    """> 0 on the arm. The shader has the same formula (garment_arm)."""
    a = ARMHOLE[name]
    (px, py), (tx, ty) = a["pit"], a["top"]
    t = (p[:, 1] - py) / (ty - py)
    bow = 0.012 * np.clip(4.0 * t * (1.0 - t), 0.0, 1.0)      # the seam curves in between
    x = px + (tx - px) * np.clip(t, 0.0, 1.0) - bow + 0.45 * np.maximum(py - p[:, 1], 0.0)
    return np.abs(p[:, 0]) - x


class Mesh:
    def __init__(self, pos, tris):
        _, first, inv = np.unique(np.round(pos, 5), axis=0, return_index=True, return_inverse=True)
        self.inv = inv.reshape(-1)
        self.p = pos[first].astype(float)
        self.f = self.inv[tris]
        f, p = self.f, self.p
        n = np.cross(p[f[:, 1]] - p[f[:, 0]], p[f[:, 2]] - p[f[:, 0]])
        size = np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-14)
        self.area, self.n, self.c = size[:, 0] / 2, n / size, p[f].mean(1)
        # Slope of a value given at the corners: sum over corners of value * grad.
        self.grad = np.stack([np.cross(self.n, p[f[:, (k + 2) % 3]] - p[f[:, (k + 1) % 3]]) / size for k in range(3)], 1)
        side = np.sort(np.concatenate((f[:, :2], f[:, 1:], f[:, ::2])), axis=1)
        self.edges, back, count = np.unique(side, axis=0, return_inverse=True, return_counts=True)
        back = back.reshape(-1)
        faces = np.tile(np.arange(len(f)), 3)[np.argsort(back, kind="stable")]
        at = np.r_[0, np.cumsum(count)[:-1]]
        a, b = faces[at], faces[at + count - 1]
        self.angle = np.degrees(np.arccos(np.clip((self.n[a] * self.n[b]).sum(1), -1, 1)))
        self.hollow = ((self.c[b] - self.c[a]) * self.n[a]).sum(1) > 0
        self.piece = self._pieces()
        # Direction of the surface at every point, evened out over its neighbours.
        nv = np.zeros_like(self.p)
        for k in range(3):
            np.add.at(nv, f[:, k], self.n * self.area[:, None])
        for _ in range(12):
            near = nv.copy()
            np.add.at(near, self.edges[:, 0], nv[self.edges[:, 1]])
            np.add.at(near, self.edges[:, 1], nv[self.edges[:, 0]])
            nv = unit(near)
        self.nv = nv

    def _pieces(self):
        label = np.arange(len(self.p))
        while True:
            low = label.copy()
            np.minimum.at(low, self.edges[:, 0], label[self.edges[:, 1]])
            np.minimum.at(low, self.edges[:, 1], label[self.edges[:, 0]])
            low = low[low]
            if (low == label).all():
                return label
            label = low

    def field(self, use, slope, pins, weight=None):
        """Value per vertex whose slope is closest to `slope` on the faces `use`.
        pins: (vertices i, vertices j, share of j, value) rows held at a value."""
        f, n = self.f[use], len(self.p)
        g, area = self.grad[use], self.area[use] * (1.0 if weight is None else weight[use])
        k = np.einsum("fia,fja,f->fij", g, g, area)
        rhs = np.zeros(n)
        np.add.at(rhs, f, np.einsum("fia,fa,f->fi", g, slope[use], area))
        i, j, t, val = (np.concatenate([np.atleast_1d(p[q]) for p in pins]) for q in range(4))
        stiff = 40.0
        np.add.at(rhs, i, stiff * (1 - t) * val)
        np.add.at(rhs, j, stiff * t * val)
        diag = np.full(n, 1e-9)
        for q in range(3):
            np.add.at(diag, f[:, q], k[:, q, q])
        np.add.at(diag, i, stiff * (1 - t) ** 2)
        np.add.at(diag, j, stiff * t ** 2)

        def mul(x):
            y = 1e-9 * x
            np.add.at(y, f, np.einsum("fij,fj->fi", k, x[f]))
            r = stiff * ((1 - t) * x[i] + t * x[j])
            np.add.at(y, i, (1 - t) * r)
            np.add.at(y, j, t * r)
            return y

        x = np.zeros(n)
        r = rhs - mul(x)
        z = r / diag
        d, rz = z.copy(), (r * z).sum()
        for _ in range(4000):
            q = mul(d)
            a = rz / (d * q).sum()
            x += a * d
            r -= a * q
            if np.abs(r).max() < 1e-10:
                break
            z = r / diag
            new = (r * z).sum()
            d = z + new / rz * d
            rz = new
        x[np.setdiff1d(np.arange(n), f)] = np.nan
        return x


class Ring:
    """A closed line round a limb: height along the axis as a smooth function of the angle."""

    def __init__(self, origin, axis, front, waves):
        self.o, self.a = np.asarray(origin, float), axis / np.linalg.norm(axis)
        r = front - self.a * (front @ self.a)
        self.r = r / np.linalg.norm(r)
        self.s, self.waves = np.cross(self.a, self.r), waves

    def polar(self, p):
        q = p - self.o
        return np.arctan2(q @ self.s, q @ self.r), q @ self.a

    def basis(self, angle):
        k = np.arange(1, self.waves + 1)
        return np.concatenate((np.ones((len(angle), 1)), np.cos(angle[:, None] * k), np.sin(angle[:, None] * k)), 1)

    def fit(self, p, near, reach):
        """Through the points p that agree with each other, starting at height `near`."""
        w, t = self.polar(p)
        b = self.basis(w)
        self.x = np.zeros(b.shape[1])
        self.x[0] = near
        for step in np.geomspace(reach, 0.004, 14):
            hit = np.abs(t - b @ self.x) < step
            soft = 1e-3 * hit.sum() * np.diag(np.r_[0, np.tile(np.arange(1, self.waves + 1) ** 2, 2)])
            self.x = np.linalg.solve(b[hit].T @ b[hit] + soft, b[hit].T @ t[hit])
        self.off = float(np.abs(t - b @ self.x)[hit].mean())
        return self

    def above(self, p):
        w, t = self.polar(p)
        return t - self.basis(w) @ self.x

    def line(self, count=720):
        w = np.linspace(-np.pi, np.pi, count, endpoint=False)
        return w, self.basis(w) @ self.x


def pins(m, ring, verts, crease, value=0.0):
    """Rows for Mesh.field that put the ring at `value`: every vertex in its crease, and
    where it has none the points where it crosses an edge between the vertices `verts`."""
    e = m.edges[verts[m.edges].all(1)]
    s = ring.above(m.p)
    c = m.edges[crease]
    c = np.unique(c[((np.abs(s[c]) < 0.004) & verts[c]).all(1)])
    a, b = s[e[:, 0]], s[e[:, 1]]
    hit = ((a > 0) != (b > 0)) & ~np.isin(e, c).any(1)
    i, j, t = e[hit, 0], e[hit, 1], a[hit] / (a[hit] - b[hit])
    far = np.ones(len(i), bool)
    if len(c):
        at = m.p[i] * (1 - t[:, None]) + m.p[j] * t[:, None]
        far = np.sqrt(((at[:, None] - m.p[c][None]) ** 2).sum(-1)).min(1) > 0.02
    return (np.r_[i[far], c], np.r_[j[far], c], np.r_[t[far], np.zeros(len(c))],
            np.full(far.sum() + len(c), float(value)))


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-9)


def measure(name, pos, tris, joints, tone, warm):
    """Per triangle of the painted texture, tone: linear brightness, warm: skin or hair."""
    m = Mesh(pos, tris)
    j = joints
    body = m.piece == np.bincount(m.piece[(np.abs(m.p[:, 0]) < 0.2) & (m.p[:, 1] < j["Neck"][1]) & (m.p[:, 1] > j["LeftLeg"][1])]).argmax()
    crease = m.hollow & (m.angle > 22.0) & body[m.edges[:, 0]]
    mid = m.p[m.edges].mean(1)
    arm = armhole(name, m.p)
    arm_f, arm_e = armhole(name, m.c), armhole(name, mid)
    front = np.array([0.0, 0.0, 1.0])
    lit = body[m.f[:, 0]]
    info, rings = {}, {}

    def by_tone(ring, sel, near, reach, dark_above):
        """No crease here: the ring that best splits the dark cloth from the light skin."""
        w, t = ring.polar(m.c[sel])
        dark = tone[sel] < 0.045
        if not dark_above:
            dark = ~dark
        pts = []
        for k in range(24):
            here = np.abs((w - (k + 0.5) / 24 * 2 * np.pi + np.pi + np.pi) % (2 * np.pi) - np.pi) < 0.26
            here &= np.abs(t - near) < reach
            if here.sum() < 8:
                continue
            cut = np.linspace(near - reach, near + reach, 81)
            miss = [(m.area[sel][here] * ((t[here] > c) != dark[here])).sum() for c in cut]
            good = cut[np.array(miss) <= min(miss) + 1e-9]
            a = (k + 0.5) / 24 * 2 * np.pi - np.pi
            pts.append(ring.o + ring.a * good.mean() + 0.1 * (ring.r * np.cos(a) + ring.s * np.sin(a)))
        return ring.fit(np.array(pts), near, reach)

    # The torso.
    hips = (j["LeftUpLeg"] + j["RightUpLeg"]) / 2
    trunk = (arm_e < 0) & (np.abs(mid[:, 0]) < 0.22)
    hem = Ring([0, 0, hips[2]], UP, front, 6).fit(mid[crease & trunk & (np.abs(mid[:, 1] - hips[1] - 0.09) < 0.035)], hips[1] + 0.09, 0.03)
    edge = collar_path(m, body, crease, warm, j["Neck"])
    collar = Ring([0, 0, j["Neck"][2]], UP, front, 8)
    collar.fit(m.p[edge], float(np.median(m.p[edge, 1])), 0.09)
    rings["hem"], rings["collar"] = hem, collar

    zone_v = body & (arm < 0.05) & (m.p[:, 1] > hips[1] - 0.12) & (m.p[:, 1] < j["Neck"][1] + 0.14)
    zone = zone_v[m.f].all(1)
    rise = m.n * -m.n[:, 1:2] + UP                          # "up" within the surface
    steep = np.linalg.norm(rise, axis=1)
    torso_v = m.field(zone, unit(rise), [pins(m, hem, zone_v & (np.abs(hem.above(m.p)) < 0.05), crease)], np.clip(steep * 1.6, 0.05, 1.0))
    round_ = unit(np.cross(UP, m.n))
    out = round_ * np.where(m.n[:, 2:] > 0, 1.0, -1.0) * np.where(m.c[:, :1] > 0, 1.0, -1.0)
    e = m.edges[zone_v[m.edges].all(1)]
    a, b = m.p[e[:, 0], 0], m.p[e[:, 1], 0]
    c = (a > 0) != (b > 0)
    centre = (e[c, 0], e[c, 1], a[c] / (a[c] - b[c]), np.zeros(c.sum()))
    torso_u = m.field(zone, out, [centre], np.clip(np.linalg.norm(np.cross(UP, m.n), axis=1), 0.05, 1.0))
    below = np.full(len(m.p), -1.0)
    w, h = collar.line()
    # The line itself lies on the cloth: its radius is that of the nearest vertices.
    ang, _ = collar.polar(m.p)
    on = body & (np.abs(collar.above(m.p)) < 0.012) & (np.abs(m.p[:, 0]) < 0.11)
    rad = np.hypot(*(m.p[:, [0, 2]] - collar.o[[0, 2]]).T)
    order = np.argsort(ang[on])
    r = np.interp(w, ang[on][order], rad[on][order], period=2 * np.pi)
    line = collar.o + collar.a * h[:, None] + r[:, None] * (collar.r * np.cos(w)[:, None] + collar.s * np.sin(w)[:, None])
    near_neck = body & (m.p[:, 1] > j["Neck"][1] - 0.25)
    dist = lambda x: np.concatenate([np.sqrt(((x[k:k + 4000, None] - line[None]) ** 2).sum(-1)).min(1) for k in range(0, len(x), 4000)])
    d = np.full(len(m.p), 9.0)
    d[near_neck] = dist(m.p[near_neck])
    # What can be reached from the head without stepping over the edge is neck (or hair).
    e = m.edges[near_neck[m.edges].all(1)]
    wall = np.isin(np.arange(len(m.p)), edge)
    e = e[~wall[e].any(1)]
    inside = near_neck & ~wall & (m.p[:, 1] > j["Head"][1] + 0.03)
    while True:
        more = inside.copy()
        more[e[inside[e].any(1)]] = True
        if (more == inside).all():
            break
        inside = more
    # Where hair lies over the jersey the edge is not a collar.
    real = wall & (d < 0.008)
    # The slope of the distance, laid through all faces at once: smoother than its values.
    zone = near_neck[m.f].all(1) & (np.abs(m.c[:, 0]) < 0.16)
    near = m.c[zone]
    to = np.concatenate([line[((near[k:k + 4000, None] - line[None]) ** 2).sum(-1).argmin(1)] for k in range(0, len(near), 4000)])
    slope = np.zeros_like(m.c)
    slope[zone] = (near - to) * np.where(inside[m.f[zone]].any(1), -1.0, 1.0)[:, None]
    slope = unit(slope - m.n * (slope * m.n).sum(1, keepdims=True))
    on = np.nonzero(real)[0]
    smooth = m.field(zone, slope, [(on, on, np.zeros(len(on)), np.zeros(len(on)))])
    below[near_neck] = np.where(inside, -d, d)[near_neck]
    use = near_neck & ~np.isnan(smooth) & (d < 0.06)
    below[use] = np.where(inside, np.minimum(smooth, -0.0005), np.maximum(smooth, 0.0))[use]
    below[inside & (np.abs(d - np.abs(below)) > 0.02)] = -0.2
    lonely = np.ones(len(m.p), bool)                          # hair on cloth: no neck next to it
    lonely[m.edges[real[m.edges].any(1)]] = False
    below[inside & lonely & (collar.above(m.p) < -0.004)] = -0.2
    below[wall & ~real] = -0.2
    below[on] = 0.0
    below[body & ~near_neck] = 0.25

    # For prints: a jersey is a tube up to the shoulders and an arch over them, sleeves and
    # legs are tubes. The lines of a print are then straight cuts through the body.
    trunk = m.p[body & (arm < 0) & (torso_v > 0.03) & (below > 0.02)]
    pit = ARMHOLE[name]["pit"][1]
    top = trunk[trunk[:, 1] > trunk[:, 1].max() - 0.06]
    frame = dict(torso=(np.abs(trunk[trunk[:, 1] > pit - 0.05, 0]).max() * 1.04, hem.o[1] + hem.x[0], pit + 0.09, (top[:, 2].min() + top[:, 2].max()) / 2))

    def radius(ring, sel):
        _, t = ring.polar(m.p)
        d = m.p[sel & (t > ring.x[0]) & (t < ring.x[0] + 0.12)] - ring.o
        return float(np.linalg.norm(d - (d @ ring.a)[:, None] * ring.a, axis=1).mean())

    front_v = m.nv[:, 2].copy()
    # Far above the cuff and the leg band, so that nothing of a hand or a sock shows up on
    # the way from the last vertex of an arm or a leg to the first one of the body.
    arm_u, arm_v, leg_u = (np.full(len(m.p), 9.0) for _ in range(3))
    leg_v = np.where(m.p[:, 1] > j["LeftLeg"][1], 9.0, -9.0)
    for sgn, side in ((1, "Left"), (-1, "Right")):
        out_x = np.array([float(sgn), 0, 0])
        shoulder, elbow, wrist = j[side + "Arm"], j[side + "ForeArm"], j[side + "Hand"]
        on_e = (arm_e > 0) & (mid[:, 0] * sgn > 0)
        # The sleeve ends at the lowest crease above the elbow (hers has one more, where the band starts).
        cuff = Ring(shoulder, shoulder - elbow, out_x, 3)
        _, t = cuff.polar(mid)
        guess = {"man": -0.177, "woman": -0.151}[name]
        cuff.fit(mid[crease & on_e & (np.abs(t - guess) < 0.022)], guess, 0.02)
        glove = Ring(wrist, elbow - wrist, out_x, 2)
        on_f = lit & (arm_f > 0) & (m.c[:, 0] * sgn > 0)
        by_tone(glove, on_f, {"man": 0.0, "woman": 0.012}[name], 0.045, False)
        rings[side + " cuff"], rings[side + " glove"] = cuff, glove
        if sgn > 0:
            frame["arm"], frame["arm_axis"] = (*shoulder, cuff.x[0]), (*cuff.a, radius(cuff, body & (arm > 0.01) & (m.p[:, 0] > 0.01)))
        zone_v = body & (arm > -0.06) & (m.p[:, 0] * sgn > 0.05) & (m.p[:, 1] > 0.6)
        zone = zone_v[m.f].all(1)
        lower = np.clip(((m.c - elbow) @ unit((elbow - wrist)[None])[0]) / 0.1 + 0.5, 0, 1)[:, None]
        axis = unit(unit((elbow - wrist)[None]) * (1 - lower) + unit((shoulder - elbow)[None]) * lower)
        rise = axis - m.n * (axis * m.n).sum(1, keepdims=True)
        pin = pins(m, cuff, zone_v & (np.abs(cuff.above(m.p)) < 0.04), crease)
        end = pins(m, glove, zone_v & (np.abs(glove.above(m.p)) < 0.05), crease & False)
        v = m.field(zone, unit(rise), [pin])
        if sgn > 0:
            info["wrist"] = -at_pins(v, end)
        v = m.field(zone, unit(rise), [pin, end[:3] + (end[3] - info["wrist"],)])
        t = (m.p - shoulder) @ cuff.a
        u, line = around(m, zone, zone_v, axis, out_x, t, (t > -0.45) & (t < -0.02), 3)
        front_v = np.where(zone_v & (arm > 0), line, front_v)
        mine = zone_v & ~np.isnan(v)
        arm_v[mine], arm_u[mine] = v[mine], u[mine]

        hip, knee, foot = j[side + "UpLeg"], j[side + "Leg"], j[side + "Foot"]
        on_e = (arm_e < 0) & (mid[:, 0] * sgn > 0)
        on_f = lit & (arm_f < 0) & (m.c[:, 0] * sgn > 0)
        band = Ring(hip, hip - knee, out_x, 3)
        if name == "man":
            band.fit(mid[crease & on_e], -0.277, 0.02)
        else:
            by_tone(band, on_f, -0.29, 0.06, True)
        sock = Ring(foot, knee - foot, out_x, 3)
        if name == "man":
            sock.fit(mid[crease & on_e & (mid[:, 1] < 0.35)], 0.122, 0.02)
        else:
            sock.fit(sock_edge(m, tone, on_f, sock), 0.1, 0.05)
        rings[side + " leg"], rings[side + " sock"] = band, sock
        if sgn > 0:
            frame["leg"], frame["leg_axis"] = (*hip, band.x[0]), (*band.a, radius(band, body & (arm < 0) & (m.p[:, 0] > 0.01)))
        zone_v = body & (arm < 0.04) & (m.p[:, 0] * sgn > -0.012) & (m.p[:, 1] < hips[1] + 0.16)
        zone = zone_v[m.f].all(1)
        axis = np.tile(unit((hip - knee)[None]), (len(m.c), 1))
        rise = axis - m.n * (axis * m.n).sum(1, keepdims=True)
        pin = pins(m, band, zone_v & (np.abs(band.above(m.p)) < 0.05), crease)
        end = pins(m, sock, zone_v & (np.abs(sock.above(m.p)) < 0.05), crease)
        weight = np.clip(np.linalg.norm(rise, axis=1) * 1.5, 0.05, 1.0)
        v = m.field(zone, unit(rise), [pin], weight)
        if sgn > 0:
            info["sock"] = -at_pins(v, end)
        v = m.field(zone, unit(rise), [pin, end[:3] + (end[3] - info["sock"],)], weight)
        mine = zone_v & ~np.isnan(v) & (m.p[:, 0] * sgn > 0)
        leg_v[mine] = v[mine]
        # Round the leg, and on up the side of the body and over the shoulder.
        zone_v = body & (arm < 0.03) & (m.p[:, 0] * sgn > -0.012) & (m.p[:, 1] < j["Neck"][1] + 0.05)
        t = m.p[:, 1]
        up = np.clip((m.c[:, 1:2] - hips[1]) / 0.1 + 0.5, 0, 1)
        u, line = around(m, zone_v[m.f].all(1), zone_v, unit(axis * (1 - up) + UP * up), out_x, t,
                         (arm < -0.01) & (t > knee[1]) & (t < ARMHOLE[name]["pit"][1] - 0.02), 5)
        mine = zone_v & (m.p[:, 0] * sgn > 0)
        leg_u[mine] = u[mine]
        front_v = np.where(mine & (arm <= 0), line, front_v)
    # Hair, helmet and glasses are pieces of their own and wear nothing.
    for a in (arm_u, arm_v, leg_u, leg_v):
        a[~body] = -9.0
    torso_u[np.isnan(torso_u)] = 0.1
    far = np.isnan(torso_v)
    torso_v[far] = np.where(m.p[far, 1] > hips[1] + 0.09, 0.5, -0.5)
    torso_v[body & (below < -0.03)] = 0.5
    torso_v[~body], below[~body] = -9.0, -1.0
    info["height"] = float(torso_v[body & (arm < 0) & (below > 0)].max())
    info["half"] = float(np.percentile(torso_u[(torso_v > 0.05) & (torso_v < 0.25) & (arm < 0)], 99))
    for key, r in rings.items():
        print("  %-12s %6.3f m along, off by %.1f mm" % (key, r.x[0], r.off * 1000))
    print("  " + ", ".join("%s %.3f" % kv for kv in info.items()))
    print("  " + ", ".join("%s = Vector4(%.4f, %.4f, %.4f, %.4f)" % (k, *v) for k, v in frame.items()))
    out = dict(front=front_v, torso_u=torso_u, torso_v=torso_v, arm_u=arm_u, arm_v=arm_v, leg_u=leg_u, leg_v=leg_v, collar=below)
    return {k: v[m.inv].astype(np.float32) for k, v in out.items()}, info, m


def collar_path(m, body, crease, warm, neck):
    """The edge of the collar: the closed way round the neck along the edges of the mesh
    that is cheapest when it keeps to the crease, or else to where the paint changes."""
    ok = body & (np.abs(m.p[:, 1] - neck[1] + 0.02) < 0.15) & (np.abs(m.p[:, 0]) < 0.17)
    side = np.sort(np.concatenate((m.f[:, :2], m.f[:, 1:], m.f[:, ::2])), axis=1)
    key = m.edges[:, 0] * len(m.p) + m.edges[:, 1]
    at = np.searchsorted(key, side[:, 0] * len(m.p) + side[:, 1])
    hot = np.bincount(at, np.tile(warm, 3), len(key))
    size = np.linalg.norm(m.p[m.edges[:, 0]] - m.p[m.edges[:, 1]], axis=1)
    cost = size * np.where(crease, 0.06, np.where(hot == 1, 0.3, 1.5))
    q = m.p - [0, 0, neck[2]]
    way = {}
    for (i, k), c in zip(m.edges, cost):
        if ok[i] and ok[k]:
            way.setdefault(i, []).append((k, c))
            way.setdefault(k, []).append((i, c))
    # It starts in a crease at the back and may cross the middle there only once.
    back = np.unique(m.edges[crease & (hot > 0)])
    back = back[ok[back] & (q[back, 2] < 0)]
    start = back[(np.abs(q[back, 0]) + 0.3 * np.abs(q[back, 1] - neck[1] - 0.045)).argmin()]
    behind = lambda i, k: q[i, 2] < 0 and q[k, 2] < 0 and (q[i, 0] > q[start, 0]) != (q[k, 0] > q[start, 0])
    best = (9.0, None)
    left = [(k, c) for k, c in way[start] if q[k, 0] > q[start, 0]]
    right = {k: c for k, c in way[start] if q[k, 0] <= q[start, 0]}
    heap = [(c, int(k), (int(k),)) for k, c in left]
    done = {int(start)}
    heapq.heapify(heap)
    while heap:
        c, i, path = heapq.heappop(heap)
        if c >= best[0]:
            break
        if i in done:
            continue
        done.add(i)
        if i in right and c + right[i] < best[0] and len(path) > 6:
            best = (c + right[i], path)
        for k, more in way[i]:
            if k not in done and not behind(i, k):
                heapq.heappush(heap, (c + more, int(k), path + (int(k),)))
    return np.array((int(start),) + best[1])


def sock_edge(m, tone, sel, ring):
    """Points where the light sock ends (the skin above is darker)."""
    w, t = ring.polar(m.c[sel])
    sock = tone[sel] > 0.45
    pts = []
    for k in range(24):
        a = (k + 0.5) / 24 * 2 * np.pi - np.pi
        here = (np.abs((w - a + np.pi) % (2 * np.pi) - np.pi) < 0.26) & (t > 0.03) & (t < 0.2)
        cut = np.linspace(0.04, 0.19, 151)
        miss = [(m.area[sel][here] * ((t[here] < c) != sock[here])).sum() for c in cut]
        good = cut[np.array(miss) <= min(miss) + 1e-9]
        pts.append(ring.o + ring.a * good.mean() + 0.05 * (ring.r * np.cos(a) + ring.s * np.sin(a)))
    return np.array(pts)


def at_pins(value, pin):
    i, j, t, _ = pin
    return float(np.mean((1 - t) * value[i] + t * value[j]))


def around(m, zone, zone_v, axis, out_x, along, fit, waves):
    """Distance round a limb from its outer line, growing to the front and to the back.
    The line runs where the surface faces neither way, evened out to a polynomial of the
    degree `waves` in the coordinate `along`; also returns on which side of it (or of the
    inner line) each vertex lies, > 0 in front."""
    turn = unit(np.cross(axis, m.n))
    ahead = turn * np.where((m.n[:, 2:]) > 0, 1.0, -1.0) * (-1.0 if out_x[0] > 0 else 1.0)
    outside = m.nv @ out_x
    e = m.edges[(zone_v & fit & (outside > 0.4))[m.edges].all(1)]
    a, b = m.nv[e[:, 0], 2], m.nv[e[:, 1], 2]
    c = (a > 0) != (b > 0)
    i, j, t = e[c, 0], e[c, 1], a[c] / (a[c] - b[c])
    at, z = along[i] * (1 - t) + along[j] * t, m.p[i, 2] * (1 - t) + m.p[j, 2] * t
    lo, hi = at.min(), at.max()
    basis = lambda x: np.vander((np.clip(x, lo, hi) - lo) / (hi - lo) * 2 - 1, waves + 1)
    w = np.ones(len(at))
    for _ in range(20):
        k = np.linalg.lstsq(basis(at) * w[:, None], z * w, rcond=None)[0]
        w = 1 / np.sqrt(1 + ((basis(at) @ k - z) / 0.006) ** 2)
    s = m.p[:, 2] - basis(along) @ k
    e = m.edges[(zone_v & (outside > 0.1))[m.edges].all(1)]
    a, b = s[e[:, 0]], s[e[:, 1]]
    c = (a > 0) != (b > 0)
    i, j, t = e[c, 0], e[c, 1], a[c] / (a[c] - b[c])
    ahead *= np.where((m.n[:, 2] > 0) == (m.c[:, 2] > (basis(along[m.f].mean(1)) @ k)), 1.0,
                      np.where(m.n @ out_x > 0.5, -1.0, 1.0))[:, None]
    u = m.field(zone, ahead, [(i, j, t, np.zeros(len(i)))])
    mix = np.clip((outside + 0.1) / 0.5, 0, 1)
    return np.nan_to_num(u), m.nv[:, 2] * (1 - mix) + np.clip(s / 0.03, -1, 1) * mix
