# Test fixtures

Six AI-generated faces from the Hugging Face dataset **Open and Closed Eyes Dataset**, `MichalMlodawski/closed-open-eyes` (https://huggingface.co/datasets/MichalMlodawski/closed-open-eyes), licensed under the **Open Data Commons Attribution License (ODC-By) v1.0** (https://opendatacommons.org/licenses/by/1-0/), which allows redistribution with attribution. The images are unchanged (512 × 512 JPEG); each file name starts with the dataset's `Image_id`, followed by its `Label`.

| File | Dataset `Image_id` | Label |
| --- | --- | --- |
| `022548_closed_eyes.jpg` | 22548 | closed_eyes |
| `048171_closed_eyes.jpg` | 48171 | closed_eyes |
| `054172_closed_eyes.jpg` | 54172 | closed_eyes |
| `093327_open_eyes.jpg` | 93327 | open_eyes |
| `101649_open_eyes.jpg` | 101649 | open_eyes |
| `104330_open_eyes.jpg` | 104330 | open_eyes |

They are used only to assemble short synthetic videos in `tests/test_pipeline.py`. They come from the held-out half of the validation sample (`VALIDATION.md`), not from the half the pipeline was tuned on.
