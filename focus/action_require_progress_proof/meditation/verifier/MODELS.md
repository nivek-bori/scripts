# Model files

Both files live in `models/`, are part of the repository, and are read only from disk by `verify.py` through OpenCV (`cv2.FaceDetectorYN` and `cv2.dnn`). `setup.sh` checks each against the SHA-256 below (it reads the `File` and `SHA-256` lines, so keep that format). Total: 5,097,306 bytes.

## YuNet face detector (2023mar)

- File: `models/face_detection_yunet_2023mar.onnx`
- SHA-256: `8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4`
- Size: 232,589 bytes
- Source: https://github.com/opencv/opencv_zoo/raw/main/models/face_detection_yunet/face_detection_yunet_2023mar.onnx (OpenCV Zoo, `models/face_detection_yunet`)
- Licence: MIT (Copyright (c) 2020 Shiqi Yu), as stated in OpenCV Zoo's `models/face_detection_yunet/LICENSE`.
- Used for: finding the face in each moment (the largest one when there are several), and the two eye centres among its five landmarks, which set how the face is turned before the landmark network sees it.

## MediaPipe Face Mesh V2 landmarks (Face Landmarker, 478 points)

- File: `models/face_landmarker_256x256.onnx`
- SHA-256: `111795f8703cdeb6d0c68a9f3cc966a0f23f8786bb00f4577a11f461fc4276ac`
- Size: 4,864,717 bytes
- Source: https://github.com/yakhyo/mediapipe-face-mesh-onnx/releases/download/weights/face_landmarker_Nx3x256x256.onnx (release `weights` of https://github.com/yakhyo/mediapipe-face-mesh-onnx). It is Google's `face_landmarks_detector.tflite` from MediaPipe's `face_landmarker.task`, its float16 weights read into an equivalent network and exported to ONNX; that repository reports agreement with Google's model to within 6e-4 px. Model card: https://storage.googleapis.com/mediapipe-assets/Model%20Card%20MediaPipe%20Face%20Mesh%20V2.pdf
- Licence: Apache 2.0 (Google's MediaPipe weights, and the conversion repository).
- Input `N×3×256×256` RGB in `[0, 1]`: a square crop 1.2 times the long side of YuNet's face box, turned so the eyes are level. Outputs `landmarks` (478 × x, y, z in crop pixels) and `score` (a face-presence logit).
- Used for: placing six points around each eye (MediaPipe mesh points 33, 160, 158, 133, 153, 144 and 362, 385, 387, 263, 373, 380). The eye opening is the lid gap divided by the eye's width, averaged over both eyes; under 0.22 the eyes count as closed. It is run only by `cv2.dnn`; no MediaPipe library is used.

## Measured and not used

The earlier helper had chosen the Open Model Zoo `open-closed-eye-0001` classifier (`open_closed_eye.onnx`, Apache 2.0, SHA-256 `4daa100034482525a26c9afb9297c16580a531189e66e3d2b2ac7d32becfd593`, trained on infrared eye crops). Its outputs are `[closed, open]`, not `[open, closed]` as first recorded here. On ordinary colour faces at Kevin's size it reached at best about 89% closed kept with 89% open caught (see `VALIDATION.md`), far short of what a 97% bar needs, so it was removed from `models/`.
