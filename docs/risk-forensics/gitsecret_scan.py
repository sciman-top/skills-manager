"""Single-pass secret-pattern scan over git history (stdin = `git log --all -p --format=@@COMMIT %h %ad`).
Prints per-pattern hit counts and up to N masked samples each. No values are printed in full."""
import re
import sys

PATTERNS = [
    ("openai-style sk-", re.compile(r"sk-[A-Za-z0-9]{32,}")),
    ("jwt", re.compile(r"eyJ[A-Za-z0-9_-]{15,}\.eyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{10,}")),
    ("google access token ya29.", re.compile(r"ya29\.[A-Za-z0-9_-]{20,}")),
    ("google api key AIza", re.compile(r"AIza[0-9A-Za-z_-]{35}")),
    ("opencode key oc_", re.compile(r"\boc_[A-Za-z0-9]{24,}")),
    ("github pat", re.compile(r"\b(ghp|gho|ghu|ghs)_[A-Za-z0-9]{36}\b|github_pat_[A-Za-z0-9_]{40,}")),
    ("cockpit gateway key agt_gw_", re.compile(r"agt_gw_[A-Za-z0-9]{16,}")),
    ("cockpit local key agt_codex_", re.compile(r"agt_codex_[A-Za-z0-9]{16,}")),
    ("zhipu key id.secret", re.compile(r"\b[0-9a-f]{32}\.[A-Za-z0-9]{16}\b")),
    ("aws access key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("private key block", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("bearer token long", re.compile(r"Bearer\s+[A-Za-z0-9._-]{40,}")),
    ("deepseek/other sk- short", re.compile(r"\bsk-[A-Za-z0-9]{20,31}\b")),
    ("relay url path token", re.compile(r"https?://[A-Za-z0-9.-]+(?::\d+)?/[0-9a-f]{16,}/v1")),
]
SAMPLES = 4
commit = ""
counts = {name: 0 for name, _ in PATTERNS}
commits = {name: [] for name, _ in PATTERNS}
files = {name: [] for name, _ in PATTERNS}
cur_file = ""
path_re = re.compile(r"^\+\+\+ b/(.*)$")
commit_re = re.compile(r"^@@COMMIT (\S+) (.*)$")
for line in sys.stdin:
    line = line.rstrip("\n")
    m = commit_re.match(line)
    if m:
        commit = m.group(1) + " " + m.group(2)[:10]
        continue
    if line.startswith("diff --git"):
        continue
    m = path_re.match(line)
    if m:
        cur_file = m.group(1)
        continue
    if not line.startswith("+") or line.startswith("+++"):
        continue
    for name, rx in PATTERNS:
        mm = rx.search(line)
        if mm:
            counts[name] += 1
            if len(commits[name]) < SAMPLES:
                v = mm.group(0)
                files[name].append("%s | %s | %s…%s(len %d)" % (commit, cur_file[:70], v[:6], v[-2:], len(v)))
for name, _ in PATTERNS:
    print("%-28s hits=%d" % (name, counts[name]))
    for s in files[name]:
        print("      " + s)
