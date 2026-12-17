"""Poll codex gateway request log until idle >= IDLE_MS, or timeout.
Usage: idle_watch.py <db> [idle_seconds] [timeout_seconds] [poll_seconds]
Exit 0 = idle window reached; exit 1 = still busy at timeout."""
import sqlite3
import sys
import time


def main():
    db = sys.argv[1]
    idle_s = float(sys.argv[2]) if len(sys.argv) > 2 else 180.0
    timeout_s = float(sys.argv[3]) if len(sys.argv) > 3 else 900.0
    poll_s = float(sys.argv[4]) if len(sys.argv) > 4 else 20.0
    uri = "file:" + db.replace("\\", "/") + "?mode=ro"
    con = sqlite3.connect(uri, uri=True, timeout=5)
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        row = con.execute("select timestamp from request_logs order by id desc limit 1").fetchone()
        latest_ms = row[0] if row and row[0] else 0
        age_ms = time.time() * 1000 - latest_ms
        if age_ms >= idle_s * 1000:
            print("IDLE age_s=%.0f" % (age_ms / 1000))
            return 0
        print("busy age_s=%.0f" % (age_ms / 1000), flush=True)
        time.sleep(poll_s)
    print("TIMEOUT still busy")
    return 1


if __name__ == "__main__":
    sys.exit(main())
