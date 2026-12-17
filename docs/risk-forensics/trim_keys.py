"""Remove given apiKeys (by id) from the OpenCode Go provider in Cockpit codex_model_providers.json.
Usage: trim_keys.py <json-path> <keep-id> <remove-id> [<remove-id>...]
Validates: keep-id stays, every remove-id existed, result re-parses."""
import json
import sys


def main():
    path, keep_id, remove_ids = sys.argv[1], sys.argv[2], set(sys.argv[3:])
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    for p in data:
        if p.get("name") != "OpenCode Go":
            continue
        ids = [k.get("id") for k in p["apiKeys"]]
        missing = remove_ids - set(ids)
        if missing:
            raise SystemExit("ABORT: remove ids not present: %s" % missing)
        if keep_id not in ids:
            raise SystemExit("ABORT: keep id not present: %s" % keep_id)
        p["apiKeys"] = [k for k in p["apiKeys"] if k.get("id") not in remove_ids]
        print("OpenCode Go keys %d -> %d (kept %s)" % (len(ids), len(p["apiKeys"]), keep_id))
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
    # re-parse validation
    with open(path, "r", encoding="utf-8") as f:
        json.load(f)
    print("json valid")


if __name__ == "__main__":
    main()
