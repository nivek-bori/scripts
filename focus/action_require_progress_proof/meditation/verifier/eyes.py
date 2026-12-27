# Judges one upright frame: YuNet finds the largest face, MediaPipe's Face Mesh V2 network places the
# eyelids, and the eyes count as closed when the lids are close together. Both networks run in cv2.dnn.
import math
import os

import cv2
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
FACE_MODEL = os.path.join(HERE, "models", "face_detection_yunet_2023mar.onnx")
MESH_MODEL = os.path.join(HERE, "models", "face_landmarker_256x256.onnx")

# How the pipeline looks at a frame. Chosen on the development half of the test faces (VALIDATION.md).
DETECT_LONG_SIDE = 960      # frames are shrunk to this long side to find the face
FACE_SCORE = 0.6            # YuNet's confidence needed to accept a face
MESH_SIZE = 256             # the landmark network's input size
MESH_MARGIN = 0.10          # added on each side of YuNet's face box before the landmark network sees it
CLOSED_BELOW = 0.22         # eye opening (lid gap / eye width, both eyes averaged) under which the eyes are closed

# MediaPipe mesh points per eye: corner, two upper lid points, other corner, two lower lid points.
RIGHT_EYE = (33, 160, 158, 133, 153, 144)
LEFT_EYE = (362, 385, 387, 263, 373, 380)

CLOSED, OPEN, MISSING = "closed", "open", "missing"


def eye_opening(points, idx):
    """Mean height of the lid gap divided by the eye's width, the usual eye aspect ratio."""
    a, b, c, d, e, f = (points[i] for i in idx)
    width = np.linalg.norm(a - d)
    if width < 1e-6:
        return None
    return float((np.linalg.norm(b - f) + np.linalg.norm(c - e)) / (2.0 * width))


def closed_score(opening):
    """0..1, at or above 0.5 exactly when the eyes count as closed (for samples.csv)."""
    return round(min(1.0, max(0.0, 1.0 - opening / (2.0 * CLOSED_BELOW))), 3)


class Judge:
    """Holds the two networks. judge(frame) -> dict(verdict, opening, face, eye_points)."""

    def __init__(self):
        for path in (FACE_MODEL, MESH_MODEL):
            if not os.path.isfile(path):
                raise EnvironmentError("model file models/%s is missing" % os.path.basename(path))
        self.detector = cv2.FaceDetectorYN.create(FACE_MODEL, "", (320, 320), FACE_SCORE, 0.3, 50)
        self.mesh = cv2.dnn.readNetFromONNX(MESH_MODEL)
        self.outputs = self.mesh.getUnconnectedOutLayersNames()
        self.size = None

    def find_face(self, frame):
        """The largest face as (x, y, w, h, right_eye, left_eye) in frame pixels, or None."""
        h, w = frame.shape[:2]
        scale = min(1.0, DETECT_LONG_SIDE / float(max(h, w)))
        small = frame if scale == 1.0 else cv2.resize(frame, (round(w * scale), round(h * scale)), interpolation=cv2.INTER_AREA)
        size = (small.shape[1], small.shape[0])
        if size != self.size:
            self.detector.setInputSize(size)
            self.size = size
        _, faces = self.detector.detect(small)
        if faces is None or len(faces) == 0:
            return None
        f = max(faces, key=lambda r: r[2] * r[3]) / scale
        return (float(f[0]), float(f[1]), float(f[2]), float(f[3]), (float(f[4]), float(f[5])), (float(f[6]), float(f[7])))

    def landmarks(self, frame, face):
        """478 mesh points in frame pixels and the network's face-presence logit."""
        x, y, w, h, a, b = face
        side = (1.0 + 2.0 * MESH_MARGIN) * max(w, h)
        cx, cy = x + w / 2.0, y + h / 2.0
        angle = math.degrees(math.atan2(b[1] - a[1], b[0] - a[0]))
        m = cv2.getRotationMatrix2D((cx, cy), angle, MESH_SIZE / side)
        m[0, 2] += MESH_SIZE / 2.0 - cx
        m[1, 2] += MESH_SIZE / 2.0 - cy
        crop = cv2.warpAffine(frame, m, (MESH_SIZE, MESH_SIZE), flags=cv2.INTER_LINEAR)
        blob = (crop[:, :, ::-1].astype(np.float32) / 255.0).transpose(2, 0, 1)[None]
        self.mesh.setInput(np.ascontiguousarray(blob))
        outs = dict(zip(self.outputs, self.mesh.forward(self.outputs)))
        pts = outs["landmarks"].reshape(-1, 3)[:, :2].astype(np.float64)
        inv = cv2.invertAffineTransform(m)
        pts = pts @ inv[:, :2].T + inv[:, 2]
        return pts, float(outs["score"].ravel()[0])

    def judge(self, frame):
        face = self.find_face(frame)
        if face is None:
            return {"verdict": MISSING, "opening": None, "face": None, "eyes": None}
        pts, logit = self.landmarks(frame, face)
        r, l = eye_opening(pts, RIGHT_EYE), eye_opening(pts, LEFT_EYE)
        if logit < 0 or r is None or l is None:
            return {"verdict": MISSING, "opening": None, "face": face[:4], "eyes": None}
        opening = (r + l) / 2.0
        eyes = (pts[list(RIGHT_EYE)], pts[list(LEFT_EYE)])
        return {"verdict": CLOSED if opening < CLOSED_BELOW else OPEN, "opening": opening, "face": face[:4], "eyes": eyes}
