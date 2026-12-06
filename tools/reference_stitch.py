"""Reference (numpy) implementation of the on-device stitching pipeline.

The Dart implementation in packages/signbridge_core must match this frame by frame (tolerance 1e-3).
It mirrors upstream spoken_to_signed.gloss_to_pose.concatenate, with three deliberate improvements:
  * joins use a cubic Hermite gap (velocity matched, length scaled by hand travel) instead of a 2-frame linear pad,
  * low-pass filtering runs per contiguous visible run, so hidden points (stored as 0) never bleed into the signal,
  * per-sign cap is configurable (upstream: 0.8 s).

Usage: uv run reference_stitch.py --fixtures ../packages/signbridge_core/test/fixtures
"""

import argparse
import json
import math
import zlib
from pathlib import Path

import numpy as np
import scipy.signal

ROOT = Path(__file__).resolve().parent.parent
LEX = ROOT / "app" / "assets" / "lexicon"

FPS = 30
BUTTER_B, BUTTER_A = scipy.signal.butter(4, 6.0 / (FPS / 2), btype="low")
BUTTER_ZI = scipy.signal.lfilter_zi(BUTTER_B, BUTTER_A)
PADLEN = 3 * max(len(BUTTER_A), len(BUTTER_B))


class Lexicon:
    def __init__(self, directory=LEX):
        self.header = json.loads((directory / "lexicon.json").read_text())
        self.bin = (directory / "lexicon.bin").read_bytes()
        self.entries = {e["w"]: e for e in self.header["entries"]}
        self.points = len(self.header["points"])
        face = next(c for c in self.header["components"] if c["name"] == "FACE_LANDMARKS")
        self.face = (face["start"], face["start"] + face["count"])
        self.idx = {p: i for i, p in enumerate(self.header["points"])}

    def clip(self, word):
        e = self.entries[word]
        raw = zlib.decompress(self.bin[e["o"]: e["o"] + e["n"]])
        f, p = e["f"], self.points
        delta = np.frombuffer(raw[: p * 2 * f * 2], dtype="<i2").reshape(p, 2, f)
        q = np.cumsum(delta.astype(np.int32), axis=2).astype(np.int16)
        data = q.transpose(2, 0, 1).astype(np.float64) / self.header["scale"]
        vis = np.unpackbits(np.frombuffer(raw[p * 2 * f * 2:], dtype=np.uint8), bitorder="little")[: f * p]
        return data, vis.reshape(f, p).astype(bool), (e["s"], e["e"])


def resample(data, vis, n):
    """Linear resample to n frames; a point is visible only where both neighbours are (else nearest visible)."""
    f = len(data)
    if n == f or f < 2:
        return data, vis
    out = np.zeros((n,) + data.shape[1:])
    ovis = np.zeros((n, data.shape[1]), dtype=bool)
    for j in range(n):
        t = j * (f - 1) / (n - 1) if n > 1 else 0.0
        a = min(int(math.floor(t)), f - 2)
        w = t - a
        va, vb = vis[a], vis[a + 1]
        both = va & vb
        out[j][both] = data[a][both] * (1 - w) + data[a + 1][both] * w
        only_a = va & ~vb
        only_b = vb & ~va
        near_a = bool(w < 0.5)
        out[j][only_a & near_a] = data[a][only_a & near_a]
        out[j][only_b & (not near_a)] = data[a + 1][only_b & (not near_a)]
        ovis[j] = both | (only_a & near_a) | (only_b & (not near_a))
    return out, ovis


def process_sign(data, vis, span, first, last, max_frames):
    s, e = span
    s = max(0, min(s, len(data) - 1))
    e = max(s + 1, min(e, len(data)))
    sd, sv = data[s:e], vis[s:e]
    if max_frames and len(sd) > max_frames:
        sd, sv = resample(sd, sv, max_frames)
    parts_d = ([data[:s]] if first and s > 0 else []) + [sd] + ([data[e:]] if last and e < len(data) else [])
    parts_v = ([vis[:s]] if first and s > 0 else []) + [sv] + ([vis[e:]] if last and e < len(data) else [])
    return np.concatenate(parts_d), np.concatenate(parts_v)


def connection_point(d1, v1, d2, v2, face, window=0.3):
    p1 = math.ceil(min(window * FPS, len(d1) * window))
    p2 = math.ceil(min(window * FPS, len(d2) * window))
    last, lc = d1[len(d1) - p1:], v1[len(d1) - p1:].astype(np.float64)
    first, fc = d2[:p2], v2[:p2].astype(np.float64)
    keep = np.ones(d1.shape[1])
    keep[face[0]:face[1]] = 0
    sq = ((last[:, None] - first[None, :]) ** 2).sum(-1)
    w = lc[:, None] * fc[None, :] * keep
    tot = w.sum(-1)
    dist = np.where(tot > 0, np.sqrt((w * sq).sum(-1) / np.maximum(tot, 1e-8)), np.inf)
    i, j = np.unravel_index(np.argmin(dist), dist.shape)  # first minimum, row-major
    return len(d1) - p1 + int(i), int(j)


def velocity(data, vis, at, direction):
    """One-frame velocity at an endpoint (backward diff at the end of A, forward diff at the start of B)."""
    other = at - direction
    if other < 0 or other >= len(data):
        return np.zeros(data.shape[1:])
    v = (data[at] - data[other]) * direction
    v[~(vis[at] & vis[other])] = 0
    return v


def gap_frames(a, va, b, vb, hands):
    m = va & vb
    m[[i for i in range(len(m)) if i not in hands]] = False
    if not m.any():
        return 2
    travel = float(np.sqrt(((a[m] - b[m]) ** 2).sum(-1)).max())
    return int(min(8, max(2, round(travel / 0.12))))


def hermite_gap(d1, v1, d2, v2, hands):
    a, b = d1[-1], d2[0]
    va, vb = v1[-1], v2[0]
    n = gap_frames(a, va, b, vb, hands)
    ta = velocity(d1, v1, len(d1) - 1, 1) * (n + 1)
    tb = velocity(d2, v2, 0, -1) * (n + 1)
    both = va & vb
    out = np.zeros((n,) + d1.shape[1:])
    for k in range(1, n + 1):
        t = k / (n + 1)
        h00 = 2 * t**3 - 3 * t**2 + 1
        h10 = t**3 - 2 * t**2 + t
        h01 = -2 * t**3 + 3 * t**2
        h11 = t**3 - t**2
        out[k - 1] = h00 * a + h10 * ta + h01 * b + h11 * tb
    out[:, ~both] = 0
    return out, np.repeat(both[None], n, axis=0)


def filtfilt_runs(data, vis, smooth_mask):
    out = data.copy()
    for p in np.flatnonzero(smooth_mask):
        v = vis[:, p]
        padded = np.concatenate(([False], v, [False]))
        edges = np.flatnonzero(padded[1:] != padded[:-1]).reshape(-1, 2)
        for s, e in edges:
            seg = data[s:e, p]
            if e - s > PADLEN:
                out[s:e, p] = scipy.signal.filtfilt(BUTTER_B, BUTTER_A, seg, axis=0)
            elif e - s >= 3:
                out[s:e, p] = scipy.signal.savgol_filter(seg, 3, 1, axis=0)
    return out


def stitch(lex: Lexicon, words, max_sign_seconds=0.8):
    clips = [lex.clip(w) for w in words]
    hands = set(range(lex.idx["LEFT_HAND_LANDMARKS/WRIST"], lex.idx["LEFT_HAND_LANDMARKS/WRIST"] + 21)) | set(
        range(lex.idx["RIGHT_HAND_LANDMARKS/WRIST"], lex.idx["RIGHT_HAND_LANDMARKS/WRIST"] + 21))
    max_frames = round(max_sign_seconds * FPS) if max_sign_seconds else 0
    n = len(clips)
    proc = [process_sign(d, v, s, i == 0, i == n - 1, max_frames) for i, (d, v, s) in enumerate(clips)]

    parts_d, parts_v, segments = [], [], []
    start, total = 0, 0
    for i in range(n):
        d, v = proc[i]
        if i < n - 1:
            end, nxt = connection_point(d, v, proc[i + 1][0], proc[i + 1][1], lex.face)
            end += 1  # include the chosen frame
        else:
            end, nxt = len(d), None
        d, v = d[start:end], v[start:end]
        segments.append((total, total + len(d)))
        parts_d.append(d)
        parts_v.append(v)
        total += len(d)
        if i < n - 1:
            nd, nv = proc[i + 1]
            gd, gv = hermite_gap(d, v, nd[nxt:], nv[nxt:], hands)
            parts_d.append(gd)
            parts_v.append(gv)
            total += len(gd)
        start = nxt

    data = np.concatenate(parts_d)
    vis = np.concatenate(parts_v)
    smooth = np.ones(lex.points, dtype=bool)
    smooth[lex.face[0]:lex.face[1]] = False
    data = filtfilt_runs(data, vis, smooth)

    for hand in ("LEFT", "RIGHT"):
        hw, bw = lex.idx[f"{hand}_HAND_LANDMARKS/WRIST"], lex.idx[f"POSE_LANDMARKS/{hand}_WRIST"]
        m = vis[:, hw]
        data[m, bw] = data[m, hw]
        vis[m, bw] = True
    data[~vis] = 0
    return data, vis, segments


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--fixtures", type=Path, default=ROOT / "packages" / "signbridge_core" / "test" / "fixtures")
    args = ap.parse_args()
    lex = Lexicon()
    cases = [["hello"], ["book", "drink"], ["mother", "go", "school"], ["#h", "#i"], ["thank you", "#b", "#o", "deaf"]]
    args.fixtures.mkdir(parents=True, exist_ok=True)
    out = {"butter": {"b": BUTTER_B.tolist(), "a": BUTTER_A.tolist(), "zi": BUTTER_ZI.tolist()}, "cases": []}
    for words in cases:
        data, vis, seg = stitch(lex, words)
        out["cases"].append({"words": words, "frames": len(data), "segments": seg,
                             "xy": np.round(data.reshape(-1), 6).tolist(),
                             "vis": vis.reshape(-1).astype(int).tolist()})
        print(words, len(data), seg)
    (args.fixtures / "stitch.json").write_text(json.dumps(out))


if __name__ == "__main__":
    main()
