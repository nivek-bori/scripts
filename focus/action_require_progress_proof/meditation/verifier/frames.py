# Decodes the moments to judge from a video file with OpenCV, turned upright by the file's own rotation:
# every frame of a time-lapse, one frame per second of real time of a normal video.
import cv2

TURN = {90: cv2.ROTATE_90_CLOCKWISE, 180: cv2.ROTATE_180, 270: cv2.ROTATE_90_COUNTERCLOCKWISE}


def open_capture(path):
    cap = cv2.VideoCapture(path, cv2.CAP_FFMPEG)
    if not cap.isOpened():
        cap = cv2.VideoCapture(path, cv2.CAP_AVFOUNDATION)
    if not cap.isOpened():
        return None
    if hasattr(cv2, "CAP_PROP_ORIENTATION_AUTO"):
        cap.set(cv2.CAP_PROP_ORIENTATION_AUTO, 0)   # turned below, from the container's own matrix
    return cap


def moments(path, kind, frames, rotation, on_progress=lambda share: None):
    """Yields (index, playback_seconds, upright frame). on_progress gets the share of the file read."""
    cap = open_capture(path)
    if cap is None:
        return
    turn = TURN.get(rotation)
    total = max(1, int(frames))
    read = 0
    next_at = 0.0
    index = 0
    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    try:
        while True:
            if not cap.grab():
                break
            read += 1
            if kind == "time-lapse":
                take = True
                at = (read - 1) / fps
            else:
                ms = cap.get(cv2.CAP_PROP_POS_MSEC)
                at = ms / 1000.0 if ms and ms > 0 else (read - 1) / fps
                take = at + 1e-6 >= next_at
            if take:
                ok, frame = cap.retrieve()
                if ok and frame is not None:
                    if turn is not None:
                        frame = cv2.rotate(frame, turn)
                    yield index, at, frame
                    index += 1
                if kind != "time-lapse":
                    next_at += 1.0
                    while next_at <= at:          # a gap in the file: skip the seconds it lacks
                        next_at += 1.0
            on_progress(min(1.0, read / float(total)))
    finally:
        cap.release()
