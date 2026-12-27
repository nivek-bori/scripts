# Validation of the eye check

Measured on this Mac on 2026-12-16 with `opencv-python-headless 4.11.0.86` and `numpy 1.26.4`. Every number below is what the code in this folder produced; nothing was tuned on the test halves. The downloaded test data was deleted afterwards; only the six fixtures in `tests/fixtures/` are kept.

## What the check does

1. Each moment's frame is turned upright from the file's own rotation matrix.
2. **YuNet** (`cv2.FaceDetectorYN`, on the frame shrunk to 960 px on its long side, confidence ≥ 0.6) finds the largest face.
3. **MediaPipe Face Mesh V2** (run by `cv2.dnn`) places the eyelids on a 256 × 256 crop 1.2 times the face box, turned so the eyes are level. A face the landmark network does not see as a face (presence logit < 0) counts as missing.
4. **Eye opening** = lid gap ÷ eye width (the eye aspect ratio), averaged over both eyes. Under **0.22** the moment is `closed`, otherwise `open`; no face is `missing`.
5. **Smoothing:** each found face takes the majority of itself and its two neighbours (3 samples, so 6 s of a 20-minute time-lapse and 3 s of a video; never across a missing face, and switched off when 3 samples would span more than 10 s, as in time-lapses over 40 minutes).
6. The best continuous 20 minutes must be at least 97% `closed` (an integer comparison, so exactly 97.0% passes).

## Test data

| Set | What | Licence | Used as |
| --- | --- | --- | --- |
| **AI-generated** | 3,000 random rows (30 random blocks of 100) of `MichalMlodawski/closed-open-eyes` on Hugging Face: AI-generated 512 × 512 portraits labelled `closed_eyes` / `open_eyes`, varied ages, skin tones, scenes and light. | ODC-By 1.0 | Split by block, alternating within each class: **development** 1,520 (800 closed, 720 open) for every choice below; **test** 1,480 (900 closed, 580 open) for the numbers. |
| **Real, closed** | Closed Eyes in the Wild (CEW), Nanjing University of Aeronautics and Astronautics: 1,192 real photos of people with both eyes closed, from the internet, at their original resolution (median face crop 167 px). | Research use only, not for commercial use. Used for this measurement only, not redistributed, deleted. | Test only. |
| **Real, both** | CEW's 100 × 100 version: the same 1,192 closed faces and 1,231 open-eyed faces from Labeled Faces in the Wild. | As above. | Test only. |
| **Small synthetic set** | BiyoVes eye states (`mehmetaytugyuruk/biyoves-faces`): 10 synthetic people at about 1000 × 1400, each with both eyes open and both closed. | CC BY 4.0 | Test only. |

**Staging.** Each face was scaled so that YuNet's face box is **270 px wide** and placed in a **1080 × 1920 portrait frame**, then run through the whole pipeline (detection, landmarks, verdict), exactly as `verify.py` runs a frame. Reduced quality: *dim* = brightness × 0.4; *blur* = Gaussian blur σ 2 px; *tilt 15° / 25°* = the frame rotated about the face; *half* = the face 135 px wide.

The real open-eyed faces exist only at 100 × 100 (about 3× upscaled to reach 270 px), and the real closed faces at a median of 167 px, so the real sets are blurrier than Kevin's 1080 × 1920 footage. No set shows faces from below with the head bowed, as in Kevin's set-up.

## Choosing the detector (development half only)

| Candidate | Best setting found | Closed kept | Open caught |
| --- | --- | --: | --: |
| Open Model Zoo `open-closed-eye-0001` (`cv2.dnn`, 32 × 32 eye crops) | crop 0.85 × eye distance, mean of both eyes, closed probability ≥ 0.3 (also tried: crop 0.4 – 1.1, grey or colour, histogram equalisation, CLAHE, flipped copies; best ROC area 0.959, best balanced accuracy 0.897) | 88.2% | 87.2% |
| **Face Mesh V2 landmarks + eye opening** (`cv2.dnn`) | crop margin 0.10 per side, opening < 0.22 | **98.5%** | **99.2%** |

(Other Face Mesh settings on the same half: margin 0, 0.05, 0.15 and thresholds 0.16 – 0.24 gave 92.6 – 99.3% closed kept against 98.3 – 100% open caught.) Faces were found in all 1,520 development images. The landmark approach was chosen; the Open Model Zoo network was removed.

## Results on the test sets

*Closed kept* = share of closed-eye faces judged `closed` (a missing face counts as not kept). *Open caught* = share of open-eye faces judged not closed. *Faces found* = share where a face was found at all.

| Set | Condition | Faces (closed / open) | Closed kept | Open caught | Faces found |
| --- | --- | --: | --: | --: | --: |
| AI-generated test | normal | 900 / 580 | 97.0% | 99.5% | 99.9% |
| | dim | | 97.4% | 99.8% | 99.9% |
| | blur | | 98.2% | 100.0% | 99.8% |
| | tilt 15° | | 97.6% | 100.0% | 99.8% |
| | tilt 25° | | 96.2% | 100.0% | 99.6% |
| | half size | | 97.9% | 99.8% | 99.9% |
| Real, closed (CEW original size) | normal | 1,192 / – | 99.1% | – | 99.5% |
| | dim | | 97.9% | – | 98.7% |
| | blur | | 99.1% | – | 99.5% |
| | tilt 15° | | 98.6% | – | 99.2% |
| | tilt 25° | | 96.6% | – | 97.5% |
| | half size | | 97.2% | – | 97.7% |
| Real, both (CEW 100 × 100, open from LFW) | normal | 1,192 / 1,231 | 98.9% | **84.1%** | 99.7% |
| | dim | | 97.5% | 85.4% | 99.1% |
| | blur | | 99.3% | 81.9% | 99.8% |
| | tilt 15° | | 98.4% | 84.2% | 99.6% |
| | tilt 25° | | 97.2% | 83.8% | 98.8% |
| | half size | | 96.9% | 83.7% | 98.7% |
| Small synthetic set | every condition | 10 / 10 | 100% | 100% | 100% |

What limits these numbers:

- **Real open eyes are caught only about 84% of the time.** The misses are mostly people smiling or squinting, looking down, behind glasses, or with naturally narrow eye openings, at 100 px source resolution. Lowering the threshold catches more of them but rejects more honest closed eyes (on half of these real faces: threshold 0.16 gives 97.5% closed kept and 93.7% open caught); the threshold was not changed on the strength of the test sets.
- **Closed-eye misses are mostly faces not found** (dim, 25° tilt, half size), which count against the 97% and are never smoothed away.
- **Eyes cast down look closed.** Seen from below with the head bowed, a downward gaze narrows the lid gap the same way closing does; the check does not tell them apart, and Kevin's own frame (below) is an example.

## Smoothing and simulated 20-minute sessions

Each simulated session draws one verdict per moment from the measured rates above (closed-eye moments: closed / open / missing in the measured shares; open-eye moments: wrongly closed at the measured rate), then applies the real `window.judge`. 1,000 sessions per cell; the numbers are **how many of 1,000 passed**. "Errors in runs" draws the same error rate in runs averaging 5 moments, to stand for stretches where one pose fools the detector. "Bouts" are open stretches of 3 – 15 moments; "single glances" are open moments scattered one at a time. *Real* uses the CEW original-size closed rates and the CEW/LFW open rate; *AI-generated* uses the AI test half.

#### Time-lapse, 600 moments 2 s apart

| Faces | Condition | Smoothing | Honest, independent errors | Honest, errors in runs | 5% open, bouts | 10% open, bouts | 5% open, single glances | 10% open, single glances |
| --- | --- | --- | --: | --: | --: | --: | --: | --: |
| Real | normal | 3 (chosen) | 1000 | 953 | 0 | 0 | 1000 | 726 |
| Real | normal | none | 1000 | 952 | 0 | 0 | 0 | 0 |
| Real | dim | 3 (chosen) | 998 | 769 | 0 | 0 | 922 | 248 |
| Real | dim | none | 941 | 765 | 0 | 0 | 0 | 0 |
| Real | blur | 3 (chosen) | 1000 | 953 | 0 | 0 | 1000 | 773 |
| Real | blur | none | 1000 | 952 | 0 | 0 | 0 | 0 |
| Real | tilt15 | 3 (chosen) | 1000 | 879 | 0 | 0 | 990 | 505 |
| Real | tilt15 | none | 997 | 876 | 0 | 0 | 0 | 0 |
| Real | tilt25 | 3 (chosen) | 772 | 521 | 0 | 0 | 397 | 22 |
| Real | tilt25 | none | 357 | 512 | 0 | 0 | 0 | 0 |
| Real | half | 3 (chosen) | 888 | 634 | 0 | 0 | 564 | 56 |
| Real | half | none | 677 | 628 | 0 | 0 | 0 | 0 |
| AI-generated | normal | 3 (chosen) | 1000 | 604 | 0 | 0 | 944 | 53 |
| AI-generated | normal | none | 547 | 579 | 0 | 0 | 0 | 0 |
| AI-generated | dim | 3 (chosen) | 1000 | 694 | 0 | 0 | 982 | 114 |
| AI-generated | dim | none | 780 | 677 | 0 | 0 | 0 | 0 |
| AI-generated | blur | 3 (chosen) | 1000 | 822 | 0 | 0 | 993 | 212 |
| AI-generated | blur | none | 987 | 815 | 0 | 0 | 0 | 0 |
| AI-generated | tilt15 | 3 (chosen) | 1000 | 721 | 0 | 0 | 981 | 123 |
| AI-generated | tilt15 | none | 835 | 706 | 0 | 0 | 0 | 0 |
| AI-generated | tilt25 | 3 (chosen) | 1000 | 473 | 0 | 0 | 811 | 16 |
| AI-generated | tilt25 | none | 185 | 446 | 0 | 0 | 0 | 0 |
| AI-generated | half | 3 (chosen) | 1000 | 772 | 0 | 0 | 987 | 154 |
| AI-generated | half | none | 937 | 762 | 0 | 0 | 0 | 0 |

#### Video, 1,200 moments 1 s apart

| Faces | Condition | Smoothing | Honest, independent errors | Honest, errors in runs | 5% open, bouts | 10% open, bouts | 5% open, single glances | 10% open, single glances |
| --- | --- | --- | --: | --: | --: | --: | --: | --: |
| Real | normal | 3 (chosen) | 1000 | 986 | 0 | 0 | 1000 | 742 |
| Real | normal | none | 1000 | 986 | 0 | 0 | 0 | 0 |
| Real | dim | 3 (chosen) | 1000 | 825 | 0 | 0 | 976 | 134 |
| Real | dim | none | 989 | 816 | 0 | 0 | 0 | 0 |
| Real | blur | 3 (chosen) | 1000 | 986 | 0 | 0 | 1000 | 817 |
| Real | blur | none | 1000 | 986 | 0 | 0 | 0 | 0 |
| Real | tilt15 | 3 (chosen) | 1000 | 932 | 0 | 0 | 999 | 477 |
| Real | tilt15 | none | 1000 | 932 | 0 | 0 | 0 | 0 |
| Real | tilt25 | 3 (chosen) | 828 | 481 | 0 | 0 | 318 | 1 |
| Real | tilt25 | none | 263 | 470 | 0 | 0 | 0 | 0 |
| Real | half | 3 (chosen) | 948 | 649 | 0 | 0 | 560 | 10 |
| Real | half | none | 707 | 645 | 0 | 0 | 0 | 0 |
| AI-generated | normal | 3 (chosen) | 1000 | 604 | 0 | 0 | 984 | 3 |
| AI-generated | normal | none | 545 | 576 | 0 | 0 | 0 | 0 |
| AI-generated | dim | 3 (chosen) | 1000 | 718 | 0 | 0 | 999 | 34 |
| AI-generated | dim | none | 852 | 705 | 0 | 0 | 0 | 0 |
| AI-generated | blur | 3 (chosen) | 1000 | 880 | 0 | 0 | 1000 | 98 |
| AI-generated | blur | none | 998 | 871 | 0 | 0 | 0 | 0 |
| AI-generated | tilt15 | 3 (chosen) | 1000 | 742 | 0 | 0 | 999 | 26 |
| AI-generated | tilt15 | none | 904 | 728 | 0 | 0 | 0 | 0 |
| AI-generated | tilt25 | 3 (chosen) | 1000 | 414 | 0 | 0 | 865 | 0 |
| AI-generated | tilt25 | none | 86 | 380 | 0 | 0 | 0 | 0 |
| AI-generated | half | 3 (chosen) | 1000 | 830 | 0 | 0 | 998 | 59 |
| AI-generated | half | none | 984 | 816 | 0 | 0 | 0 | 0 |

**Why 3-sample smoothing.** Without it, an honest session passes only 55 – 94% of the time whenever the per-moment error is near 2 – 3% (most AI-generated conditions, real faces when dim, tilted 25° or half size); with it, 100% in most of them. It removes only lone moments: an open stretch of two or more moments is never smoothed away.

**The cost, stated plainly:** if someone opens their eyes as many separate single moments (one 2-second frame at a time in a time-lapse, one second in a video), smoothing hides most of them, and a session that is 10% open that way passes up to 817 times in 1,000 on real faces. Open stretches of 6 s or more of a time-lapse (3 s of a video) are always caught.

### Targets

| Target | Met? |
| --- | --- |
| An honest all-closed session passes ≥ 99 times in 100 | **Met** on real faces in normal light, dim light, blur and 15° tilt (998 – 1000 of 1000) and on every AI-generated condition, with independent errors. **Not met** on real faces tilted 25° (772 – 828) or at half the face size (888 – 948), and **not met in any condition when errors come in runs** (414 – 986). |
| A session with eyes open 10% of the time fails ≥ 95 times in 100 | **Met** when the open time comes in stretches (0 passes in every condition). **Not met** when it comes as single isolated moments (up to 817 passes on real faces), a consequence of the smoothing. |

The 20-minute and 97% thresholds were not changed.

## Kevin's frame

`samples/kevin-timelapse-frame-360x640.jpeg` scaled to 1080 × 1920: **face found, 288 px wide**, verdict **`closed`** (eye opening 0.144, under 0.22). The eyelid points land on his lids. In that frame he is looking down at his watch with his eyes open, so this is the downcast-gaze case: from that camera angle a downward gaze is judged as closed eyes. It is one low-quality frame and only confirms that the camera angle and face size work for detection.

## Speed on this Mac

| Recording | Made as | Time |
| --- | --- | --: |
| 20:10 time-lapse, 605 frames, 1080 × 1920 HEVC stored on its side with a rotation flag (like an iPhone) | synthetic, from a fixture face 270 px wide | **12.6 s** |
| 20:00 normal video, 1080 × 1920 30 fps HEVC (36,000 frames decoded, 1,200 judged), 4 Mbit/s | synthetic, same face | **47.8 s** |

Both are under the limits (one minute and five minutes). Most of the video's time is decoding every frame; a real iPhone video at a higher bit rate will take somewhat longer to decode.

## What only a real recording can confirm

- That an iPhone time-lapse's `com.apple.quicktime.creationdate` is when recording started and the movie header's creation time is when it ended (one public report, not yet seen on Kevin's files). Run `verify.py --debug-dir DIR` on one: `metadata.json` lists every raw value and the rule that decided.
- That the real interval table (0.5 s doubling) matches what his phone writes; `metadata.json` shows the computed interval.
- How Kevin's own closed eyes score at his angle and light (`samples.csv` lists the eye opening of every moment; the crops show every moment not judged closed).
- How his open, downcast eyes score: they are likely to pass as closed.
