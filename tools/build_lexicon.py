"""Build the on-device SignBridge pose lexicon.

Reads the WLASL-derived `gloss2pose/asl/*.pose` clips (SignBridgeApp/models release v0.0) plus upstream's
ASL fingerspelling clips, does all of the heavy preprocessing once, and writes:

  lexicon.bin   concatenated zlib blobs, one per sign
  lexicon.json  header (points, limbs, fps, quantisation scale) + index (word -> blob offset/length, frames, span)

Blob layout (little endian, before zlib):
  int16 [points][2][frames]   x/y quantised as round(v * SCALE), delta-coded along time (wrapping int16)
  uint8 [ceil(frames*points/8)] visibility bits, frame-major, LSB first

Usage: uv run build_lexicon.py --out ../app/assets/lexicon [--face full|reduced]
"""

import argparse
import json
import math
import zlib
from pathlib import Path

import numpy as np
import numpy.ma as ma
from pose_format import Pose
from pose_format.utils.generic import correct_wrists, pose_normalization_info, reduce_holistic

ROOT = Path(__file__).resolve().parent.parent
WLASL_DIR = ROOT / "data" / "gloss2pose" / "gloss2pose"
FS_DIR = ROOT / "ref" / "spoken-to-signed-translation" / "spoken_to_signed" / "assets" / "fingerspelling_lexicon"

FPS = 30
SCALE = 1000.0  # normalised units (shoulder width = 1) -> int16

# MediaPipe FACEMESH contours, in drawing order. Each list is an open polyline.
FACE_CONTOURS = {
    "oval": [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148,
             176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109, 10],
    "lips_outer_lower": [61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291],
    "lips_outer_upper": [61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291],
    "lips_inner_lower": [78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308],
    "lips_inner_upper": [78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308],
    "left_eye_lower": [263, 249, 390, 373, 374, 380, 381, 382, 362],
    "left_eye_upper": [263, 466, 388, 387, 386, 385, 384, 398, 362],
    "left_brow_lower": [276, 283, 282, 295, 285],
    "left_brow_upper": [300, 293, 334, 296, 336],
    "right_eye_lower": [33, 7, 163, 144, 145, 153, 154, 155, 133],
    "right_eye_upper": [33, 246, 161, 160, 159, 158, 157, 173, 133],
    "right_brow_lower": [46, 53, 52, 65, 55],
    "right_brow_upper": [70, 63, 105, 66, 107],
}

# Reduced face: every other oval point, outer + inner lips, eyes (every other), full brows.
REDUCED_FACE = {
    "oval": FACE_CONTOURS["oval"][::2] + [10],
    "lips_outer_lower": FACE_CONTOURS["lips_outer_lower"][::2],
    "lips_outer_upper": FACE_CONTOURS["lips_outer_upper"][::2],
    "lips_inner_lower": [78, 88, 87, 14, 317, 318, 308],
    "lips_inner_upper": [78, 80, 82, 13, 312, 310, 308],
    "left_eye_lower": FACE_CONTOURS["left_eye_lower"][::2],
    "left_eye_upper": FACE_CONTOURS["left_eye_upper"][::2],
    "right_eye_lower": FACE_CONTOURS["right_eye_lower"][::2],
    "right_eye_upper": FACE_CONTOURS["right_eye_upper"][::2],
    "left_brow_upper": FACE_CONTOURS["left_brow_upper"],
    "right_brow_upper": FACE_CONTOURS["right_brow_upper"],
}

HAND_LIMBS = [(0, 1), (1, 2), (2, 3), (3, 4), (0, 5), (5, 6), (6, 7), (7, 8), (5, 9), (9, 10), (10, 11), (11, 12),
              (9, 13), (13, 14), (14, 15), (15, 16), (13, 17), (0, 17), (17, 18), (18, 19), (19, 20)]
BODY_POINTS = ["LEFT_SHOULDER", "RIGHT_SHOULDER", "LEFT_ELBOW", "RIGHT_ELBOW", "LEFT_WRIST", "RIGHT_WRIST",
               "LEFT_HIP", "RIGHT_HIP"]
BODY_LIMBS = [(0, 1), (0, 2), (2, 4), (1, 3), (3, 5), (0, 6), (1, 7), (6, 7)]
HAND_POINTS = ["WRIST", "THUMB_CMC", "THUMB_MCP", "THUMB_IP", "THUMB_TIP", "INDEX_FINGER_MCP", "INDEX_FINGER_PIP",
               "INDEX_FINGER_DIP", "INDEX_FINGER_TIP", "MIDDLE_FINGER_MCP", "MIDDLE_FINGER_PIP", "MIDDLE_FINGER_DIP",
               "MIDDLE_FINGER_TIP", "RING_FINGER_MCP", "RING_FINGER_PIP", "RING_FINGER_DIP", "RING_FINGER_TIP",
               "PINKY_MCP", "PINKY_PIP", "PINKY_DIP", "PINKY_TIP"]


def layout(face: dict[str, list[int]]):
    """Output point layout: [(component, point)], component dicts with limbs in local indices."""
    face_points = []
    for contour in face.values():
        for p in contour:
            if p not in face_points:
                face_points.append(p)
    face_limbs = sorted({tuple(sorted((face_points.index(a), face_points.index(b))))
                         for contour in face.values() for a, b in zip(contour, contour[1:], strict=False)})
    components = [
        ("POSE_LANDMARKS", BODY_POINTS, BODY_LIMBS),
        ("FACE_LANDMARKS", [str(p) for p in face_points], face_limbs),
        ("LEFT_HAND_LANDMARKS", HAND_POINTS, HAND_LIMBS),
        ("RIGHT_HAND_LANDMARKS", HAND_POINTS, HAND_LIMBS),
    ]
    points, comps, start = [], [], 0
    for name, pts, limbs in components:
        points += [(name, p) for p in pts]
        comps.append({"name": name, "start": start, "count": len(pts), "limbs": [list(map(int, li)) for li in limbs]})
        start += len(pts)
    return points, comps


def load(path: Path) -> Pose:
    pose = Pose.read(path.read_bytes())
    if pose.body.data.shape[2] != 178:
        pose = reduce_holistic(pose)
    return pose


def signing_boundary(data, conf, wrist, elbow):
    n = len(data)
    exists = conf[:, wrist] > 0
    first_nz = int(np.argmax(exists))
    last_nz = n - int(np.argmax(exists[::-1]))
    above = data[:, wrist, 1] < data[:, elbow, 1]
    if not np.any(above):
        return None
    first = int(np.argmax(above))
    last = n - int(np.argmax(above[::-1]))
    return max(first_nz, first - 5), min(last_nz, last + 5)


def active_span(data, conf, idx):
    """Port of upstream spoken_to_signed active_signing_span (elbow heuristic) on (frames, points, 2)."""
    firsts, lasts = [], []
    for hand in ("LEFT", "RIGHT"):
        b = signing_boundary(data, conf, idx[f"POSE_LANDMARKS/{hand}_WRIST"], idx[f"POSE_LANDMARKS/{hand}_ELBOW"])
        if b is not None:
            firsts.append(b[0])
            lasts.append(b[1])
    if not firsts:
        return 0, len(data)
    return min(firsts), max(lasts)


def drop_short_spans(flags, min_len):
    flags = flags.copy()
    padded = np.concatenate(([False], flags, [False]))
    edges = np.flatnonzero(padded[1:] != padded[:-1])
    for s, e in edges.reshape(-1, 2):
        if e - s < min_len:
            flags[s:e] = False
    return flags


def hide_lowered_hands(data, conf, idx, threshold=0.15, min_show_seconds=0.2):
    """Port of upstream hide_lowered_hands: a hand hanging near the hip is not signing."""
    y = data[:, :, 1]
    for hand in ("LEFT", "RIGHT"):
        wrist, shoulder, hip = (idx[f"POSE_LANDMARKS/{hand}_{p}"] for p in ("WRIST", "SHOULDER", "HIP"))
        torso = np.median(y[:, hip] - y[:, shoulder])
        if torso == 0:
            continue
        rel = (y[:, hip] - y[:, wrist]) / abs(torso)
        shown = drop_short_spans(rel >= threshold, round(min_show_seconds * FPS))
        start = idx[f"{hand}_HAND_LANDMARKS/WRIST"]
        conf[~shown, start:start + 21] = 0


def preprocess(pose: Pose, keep_indices: list[int], idx: dict[str, int], only_right_hand=False):
    pose = correct_wrists(pose)
    pose = pose.normalize(pose_normalization_info(pose.header))
    if abs(pose.body.fps - FPS) > 1e-3 and len(pose.body.data) > 1:
        pose.body = pose.body.interpolate(FPS, kind="linear")
    pose.body.fps = FPS

    data = ma.getdata(pose.body.data)[:, 0, keep_indices, :2].astype(np.float32)
    conf = (np.asarray(pose.body.confidence)[:, 0, keep_indices] > 0).astype(np.uint8)
    data = np.nan_to_num(data)
    conf[np.isnan(ma.getdata(pose.body.data)[:, 0, keep_indices, :2]).any(-1)] = 0
    data[conf == 0] = 0

    if only_right_hand:
        lh = idx["LEFT_HAND_LANDMARKS/WRIST"]
        conf[:, lh:lh + 21] = 0
        conf[:, idx["POSE_LANDMARKS/LEFT_WRIST"]] = 0

    # Trim frames where no hand is visible at the clip edges (upstream trim_pose of v1 server).
    hands = conf[:, idx["LEFT_HAND_LANDMARKS/WRIST"]] | conf[:, idx["RIGHT_HAND_LANDMARKS/WRIST"]]
    if hands.any():
        first = int(np.argmax(hands))
        last = len(hands) - int(np.argmax(hands[::-1]))
        data, conf = data[first:last], conf[first:last]

    span = active_span(data, conf, idx)
    hide_lowered_hands(data, conf, idx)
    data[conf == 0] = 0
    return data, conf, span


def encode(data: np.ndarray, conf: np.ndarray) -> bytes:
    q = np.clip(np.round(data * SCALE), -32768, 32767).astype(np.int16)  # (F, P, 2)
    q = np.ascontiguousarray(q.transpose(1, 2, 0))  # (P, 2, F)
    delta = q.copy()
    delta[:, :, 1:] = (q[:, :, 1:].astype(np.int32) - q[:, :, :-1].astype(np.int32)).astype(np.int16)
    bits = np.packbits(conf.reshape(-1), bitorder="little")
    return zlib.compress(delta.astype("<i2").tobytes() + bits.tobytes(), 9)


def decode(blob: bytes, frames: int, points: int):
    raw = zlib.decompress(blob)
    n = points * 2 * frames
    delta = np.frombuffer(raw[: n * 2], dtype="<i2").reshape(points, 2, frames)
    q = np.cumsum(delta.astype(np.int32), axis=2).astype(np.int16)  # wraps like the encoder
    data = q.transpose(2, 0, 1).astype(np.float32) / SCALE
    conf = np.unpackbits(np.frombuffer(raw[n * 2:], dtype=np.uint8), bitorder="little")[: frames * points]
    return data, conf.reshape(frames, points)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, default=ROOT / "app" / "assets" / "lexicon")
    ap.add_argument("--face", choices=["full", "reduced", "none"], default="full")
    ap.add_argument("--limit", type=int, default=0)
    args = ap.parse_args()

    face = {"full": FACE_CONTOURS, "reduced": REDUCED_FACE, "none": {}}[args.face]
    points, comps = layout(face)
    ref = load(WLASL_DIR / "asl" / "apple.pose").header
    keep = [ref.get_point_index(c, p) for c, p in points]
    idx = {f"{c}/{p}": i for i, (c, p) in enumerate(points)}

    words = [w.strip() for w in (WLASL_DIR / "words.txt").read_text(encoding="utf-8").splitlines() if w.strip()]
    jobs = [(w, WLASL_DIR / "asl" / f"{w}.pose", "wlasl", False) for w in words]
    for line in (FS_DIR / "index.csv").read_text().splitlines()[1:]:
        cols = line.split(",")
        if cols[1] == "en" and cols[2] == "ase":
            jobs.append((f"#{cols[5].lower()}", FS_DIR / cols[0], "fingerspelling", True))
    if args.limit:
        jobs = jobs[: args.limit] + [j for j in jobs if j[2] == "fingerspelling"]

    args.out.mkdir(parents=True, exist_ok=True)
    entries, blobs, offset = [], [], 0
    max_err, raw_bytes = 0.0, 0
    rng = np.random.default_rng(0)
    check = set(rng.choice(len(jobs), size=min(50, len(jobs)), replace=False).tolist())
    for i, (word, path, source, right_only) in enumerate(jobs):
        data, conf, (s, e) = preprocess(load(path), keep, idx, only_right_hand=right_only)
        blob = encode(data, conf)
        if i in check:
            dec, dconf = decode(blob, len(data), len(points))
            assert (dconf == conf).all()
            max_err = max(max_err, float(np.abs(dec - data).max()))
        entries.append({"w": word, "o": offset, "n": len(blob), "f": len(data), "s": s, "e": e, "src": source})
        blobs.append(blob)
        offset += len(blob)
        raw_bytes += data.nbytes
        if i % 200 == 0:
            print(f"{i}/{len(jobs)} {word}")

    (args.out / "lexicon.bin").write_bytes(b"".join(blobs))
    header = {"version": 1, "fps": FPS, "scale": SCALE,
              "points": [f"{c}/{p}" for c, p in points], "components": comps, "entries": entries}
    (args.out / "lexicon.json").write_text(json.dumps(header, separators=(",", ":")))

    # 512 px render: normalize_pose_size maps 1 unit (shoulder width) to 512 / 1.25 / 2 px.
    px = max_err * 512 / 1.25 / 2
    frames = sum(e["f"] for e in entries)
    print(json.dumps({"signs": len(entries), "points": len(points), "frames": frames,
                      "float32_xy_MB": round(raw_bytes / 1e6, 1), "lexicon_MB": round(offset / 1e6, 2),
                      "max_quant_error_px_at_512": round(px, 4)}, indent=1))
    assert math.isfinite(px) and px < 0.5


if __name__ == "__main__":
    main()
