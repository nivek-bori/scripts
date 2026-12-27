import hashlib
import json
import pathlib
import re
import subprocess

root = pathlib.Path(__file__).resolve().parents[2]
source = (root / "codex_review/stream.lua").read_text()
match = re.search(r"local STATIC_SCRIPT = '([^']*)'", source)
assert match, "STATIC_SCRIPT not found"
wrapper = match.group(1)
payload = ('Unicode: café 🐈\nquotes: " \' $(not-run)\n' * 3000).encode("utf-8")
argv = ["literal $(not-run)", "quote'and\"double", "semi;colon", "space value"]
child = (
    "import hashlib,json,os,sys; data=sys.stdin.buffer.read(); "
    "print(json.dumps({'digest':hashlib.sha256(data).hexdigest(),'argv':sys.argv[1:],'pid':os.getpid()}))"
)
command = ["/bin/bash", "-c", wrapper, "focus-codex", str(len(payload)), "/usr/bin/python3", "-c", child, *argv]
process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
try:
    process.stdin.write(payload)
    process.stdin.flush()
    # The parent deliberately keeps its stdin pipe open. head -c must still give
    # the exec'd child exactly the requested bytes and then EOF.
    process.wait(timeout=3)
    stdout, stderr = process.stdout.read(), process.stderr.read()
except subprocess.TimeoutExpired:
    process.kill()
    process.communicate()
    raise AssertionError("child did not receive EOF before parent stdin closed")
finally:
    process.stdin.close()
assert process.returncode == 0, stderr.decode("utf-8", "replace")
result = json.loads(stdout)
assert result["digest"] == hashlib.sha256(payload).hexdigest()
assert result["argv"] == argv
assert result["pid"] == process.pid, "exec should preserve the child PID"
print("codex_review stdin wrapper tests passed")
