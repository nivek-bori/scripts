#!/usr/bin/env python3
"""Explicit synthetic benchmark for Focus's two Codex review rubrics."""
import argparse
import json
import os
import re
import selectors
import statistics
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
CODEX = Path.home() / ".local/bin/codex"
MODELS = ["gpt-6-luna", "gpt-5.6-luna", "gpt-6.2-sol"]
RUBRIC_FILES = {
    "impulse": ROOT / "action_name_the_impulse/review.lua",
    "proof": ROOT / "action_require_progress_proof/review.lua",
}
SCHEMA_FILES = {
    "impulse": ROOT / "action_name_the_impulse/codex_solution_schema.json",
    "proof": ROOT / "action_require_progress_proof/codex_solution_schema.json",
}
EFFORTS = {"impulse": "low", "proof": "medium"}
FEEDBACK_LIMITS = {"impulse": 256, "proof": 4096}
TIMEOUT = 60


def rubric(kind):
    text = RUBRIC_FILES[kind].read_text(encoding="utf-8")
    match = re.search(r"local RUBRIC = \[\[(.*?)\]\]", text, re.S)
    if not match:
        raise RuntimeError(f"Could not extract {kind} rubric")
    return match.group(1)


def png(path, board):
    """Write a small deterministic RGB PNG; board=True draws a 9x9 Go board."""
    width = height = 450
    pixels = bytearray([238, 192, 125] * width * height)

    def dot(cx, cy, radius, color):
        for y in range(max(0, cy-radius), min(height, cy+radius+1)):
            for x in range(max(0, cx-radius), min(width, cx+radius+1)):
                if (x-cx)**2 + (y-cy)**2 <= radius**2:
                    i = (y*width+x)*3
                    pixels[i:i+3] = bytes(color)

    if board:
        grid = [45 + i * 45 for i in range(9)]
        for v in grid:
            for x in range(grid[0], grid[-1]+1):
                for yy in range(max(0, v-1), min(height, v+2)):
                    i = (yy*width+x)*3
                    pixels[i:i+3] = b"\x31\x24\x18"
            for y in range(grid[0], grid[-1]+1):
                for xx in range(max(0, v-1), min(width, v+2)):
                    i = (y*width+xx)*3
                    pixels[i:i+3] = b"\x31\x24\x18"
        for x, y, color in [(2,2,(20,20,20)),(6,6,(245,245,245)),(2,6,(20,20,20)),
                            (6,2,(245,245,245)),(4,4,(20,20,20)),(3,5,(245,245,245)),
                            (5,3,(20,20,20))]:
            dot(grid[x], grid[y], 17, (5,5,5))
            dot(grid[x], grid[y]-1, 15, color)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag+data) & 0xffffffff)

    raw = b"".join(b"\0" + pixels[y*width*3:(y+1)*width*3] for y in range(height))
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width,height,8,2,0,0,0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.write_bytes(data)


def valid_result(text, kind):
    if not isinstance(text, str) or len(text.encode("utf-8")) > (4096 if kind == "impulse" else 16 * 1024):
        return None
    try:
        obj = json.loads(text)
    except (ValueError, TypeError):
        return None
    if not isinstance(obj, dict) or set(obj) != {"verified", "feedback"}:
        return None
    if not isinstance(obj["verified"], bool) or not isinstance(obj["feedback"], str):
        return None
    feedback = obj["feedback"]
    try:
        feedback_bytes = feedback.encode("utf-8")
    except UnicodeEncodeError:
        return None
    if "\0" in feedback or len(feedback_bytes) > FEEDBACK_LIMITS[kind]:
        return None
    if kind == "proof" and not feedback.strip():
        return None
    if kind == "impulse" and not obj["verified"] and not feedback.strip():
        return None
    return obj


def prompt(case, scratch):
    data = case["data"]
    if case["review"] == "impulse":
        return rubric("impulse") + "\nSubmission (JSON):\n" + json.dumps(data, ensure_ascii=False, separators=(",", ":")), []
    attachments = []
    images = []
    for item in data["attachments"]:
        entry = {k: v for k, v in item.items() if k not in ("image",)}
        if "image" in item:
            entry["kind"] = "image"
            images.append(str((scratch / item["image"]).resolve()))
        attachments.append(entry)
    payload = {"submission": data["submission"], "attachments": attachments}
    return rubric("proof") + "\nSubmission and evidence data (JSON):\n" + json.dumps(payload, ensure_ascii=False, separators=(",", ":")), images


def run_one(model, case, scratch):
    kind = case["review"]
    text, images = prompt(case, scratch)
    args = [str(CODEX), "-a", "never", "exec", "--ephemeral", "--sandbox", "read-only",
            "--ignore-user-config", "--disable", "shell_tool", "--disable", "hooks", "--disable", "plugins",
            "--disable", "apps", "--disable", "view_image", "--no-subagents", "-c", 'web_search="disabled"',
            "--cd", str(scratch), "--skip-git-repo-check", "--color", "never", "--json",
            "--output-schema", str(SCHEMA_FILES[kind])]
    if model != "default":
        args += ["--model", model, "-c", f'model_reasoning_effort="{EFFORTS[kind]}"']
    for image in images:
        args += ["--image", image]
    args += ["--", "-"]
    start = time.monotonic()
    proc = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)
    proc.stdin.write(text.encode("utf-8")); proc.stdin.close()
    selector = selectors.DefaultSelector()
    selector.register(proc.stdout, selectors.EVENT_READ)
    buffered, final, usage, completed_at, stdout_bytes = b"", None, {}, None, 0
    deadline = start + TIMEOUT
    try:
        while time.monotonic() < deadline and completed_at is None:
            ready = selector.select(max(0, deadline-time.monotonic()))
            if not ready:
                break
            chunk = os.read(proc.stdout.fileno(), 65536)
            if not chunk:
                break
            stdout_bytes += len(chunk)
            if stdout_bytes > 128 * 1024:
                return {"failure":"stdout_limit_exceeded", "wall_seconds":round(time.monotonic()-start,3)}
            buffered += chunk
            while b"\n" in buffered:
                line, buffered = buffered.split(b"\n", 1)
                try:
                    event = json.loads(line)
                except (ValueError, UnicodeDecodeError):
                    return {"failure":"invalid_jsonl", "wall_seconds":round(time.monotonic()-start,3)}
                if event.get("type") == "item.completed":
                    item = event.get("item", {})
                    if item.get("type") == "agent_message":
                        final = valid_result(item.get("text"), kind)
                elif event.get("type") == "turn.completed":
                    u = event.get("usage", {})
                    if isinstance(u, dict):
                        usage = {key: u[key] for key in ("input_tokens", "output_tokens", "total_tokens") if isinstance(u.get(key), int)}
                    if final is not None:
                        completed_at = time.monotonic()
                    else:
                        return {"failure":"invalid_result_or_missing_message", "wall_seconds":round(time.monotonic()-start,3)}
                elif event.get("type") in ("turn.failed", "error"):
                    return {"failure":"turn_failed", "wall_seconds":round(time.monotonic()-start,3)}
        if completed_at is None:
            if time.monotonic() >= deadline:
                proc.kill()
                return {"failure":"timeout", "wall_seconds":round(time.monotonic()-start,3)}
            return {"failure":"process_ended_without_completed_turn", "wall_seconds":round(time.monotonic()-start,3)}
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill(); proc.wait()
        return {"expected":case["expected"], "actual":final["verified"], "schema_valid":True,
                "completed_seconds":round(completed_at-start,3), "wall_seconds":round(time.monotonic()-start,3), "exit_code":proc.returncode, "tokens":usage}
    finally:
        selector.close()
        if proc.poll() is None:
            proc.kill()
        try: proc.wait(timeout=2)
        except subprocess.TimeoutExpired: pass
        proc.stdout.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", action="store_true", help="required to invoke Codex")
    parser.add_argument("--models", default=",".join(MODELS), help="comma-separated candidate models; use default for production baseline")
    parser.add_argument("--cases", help="comma-separated fixture IDs (default: all)")
    parser.add_argument("--output", help="absolute path for incremental JSON results")
    args = parser.parse_args()
    models = [m.strip() for m in args.models.split(",") if m.strip()]
    known = set(MODELS) | {"default"}
    if not models or any(m not in known for m in models): parser.error("unknown or empty model selector")
    cases = json.loads((HERE / "benchmark_cases.json").read_text(encoding="utf-8"))
    if args.cases:
        selected = set(args.cases.split(",")); cases = [c for c in cases if c["id"] in selected]
        if len(cases) != len(selected): parser.error("unknown case selector")
    if not args.run:
        print(f"Configured: {len(cases)} cases; {len(models)} model(s). No benchmark run; pass --run explicitly.")
        return 0
    if not args.output or not Path(args.output).is_absolute(): parser.error("--run requires an absolute --output path")
    out = Path(args.output); out.parent.mkdir(parents=True, exist_ok=True)
    scratch = out.parent / (out.stem + "_fixtures")
    scratch.mkdir(parents=True, exist_ok=True)
    png(scratch / "go_board.png", True); png(scratch / "blank.png", False)
    results = {"models":models, "cases":[c["id"] for c in cases], "runs":[], "summary":{}}
    schedule = []
    for i, case in enumerate(cases):
        rotated = models[i % len(models):] + models[:i % len(models)]
        schedule.extend((model, case) for model in rotated)
    for index, (model, case) in enumerate(schedule, 1):
        record = {"model":model, "case":case["id"]}
        record["expected"] = case["expected"]
        record.update(run_one(model, case, scratch))
        results["runs"].append(record)
        for candidate in models:
            rows = [r for r in results["runs"] if r["model"] == candidate]
            times = [r["completed_seconds"] for r in rows if "completed_seconds" in r]
            results["summary"][candidate] = {"samples":len(rows), "passed_all":len(rows)==len(cases) and all(r.get("actual")==r.get("expected") and r.get("schema_valid") for r in rows),
                                               "median_completed_seconds":round(statistics.median(times),3) if times else None}
        out.write_text(json.dumps(results, indent=2)+"\n", encoding="utf-8")
        print(f"{index}/{len(schedule)} model={model} case={case['id']} result={record.get('actual','FAIL')} elapsed={record.get('completed_seconds',record.get('wall_seconds'))}s", flush=True)
    print(json.dumps(results["summary"], sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
