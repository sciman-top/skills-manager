"""Identify which Cockpit provider a gateway key-hash label belongs to, without printing secrets.
Usage: match_provider_key.py <codex_model_providers.json> <hash-prefix> [hash-prefix ...]"""
import hashlib
import json
import sys


def variants(s):
    out = {}
    for name in ("sha256", "sha1", "md5", "sha512"):
        h = hashlib.new(name, s.encode("utf-8")).hexdigest()
        out[name + "[0:8]"] = h[:8]
        out[name + "[0:16]"] = h[:16]
    return out


def main():
    path = sys.argv[1]
    targets = set(sys.argv[2:])
    with open(path, "r", encoding="utf-8") as f:
        providers = json.load(f)
    for p in providers:
        for k in p.get("apiKeys") or []:
            key = k.get("apiKey") or ""
            hits = []
            for hn, hv in variants(key).items():
                if hv in targets:
                    hits.append(hn)
            print("provider=%s label=%s keyId=%s keyLen=%d match=%s" % (
                p.get("name"), k.get("name"), k.get("id"), len(key), ",".join(hits) or "-"))
    # also show masked fingerprints for all keys so labels can be matched by eye
    for p in providers:
        for k in p.get("apiKeys") or []:
            key = k.get("apiKey") or ""
            fp = hashlib.sha256(key.encode("utf-8")).hexdigest()[:8]
            print("  fp sha256[0:8]=%s provider=%s keyId=%s" % (fp, p.get("name"), k.get("id")))


if __name__ == "__main__":
    main()
