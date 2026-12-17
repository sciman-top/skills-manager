"""Read-only SQLite inspector. Usage: sqlite_ro.py <db> schema | sqlite_ro.py <db> query "<sql>" [limit]
Opens with mode=ro. Masks long token-like strings in output."""
import os
import re
import sqlite3
import sys

TOKEN = re.compile(r"(?<![A-Za-z0-9])[A-Za-z0-9_\-]{28,}(?![A-Za-z0-9])")
EMAIL = re.compile(r"([A-Za-z0-9._%+-]{2})[A-Za-z0-9._%+-]*@")


def mask(v):
    s = str(v)
    s = TOKEN.sub(lambda m: m.group(0)[:4] + "…(" + str(len(m.group(0))) + ")", s)
    s = EMAIL.sub(lambda m: m.group(1) + "***@", s)
    return s


def main():
    db = sys.argv[1]
    mode = sys.argv[2]
    uri = "file:" + db.replace(os.sep, "/") + "?mode=ro"
    con = sqlite3.connect(uri, uri=True, timeout=5)
    cur = con.cursor()
    if mode == "schema":
        for (name,) in cur.execute("select name from sqlite_master where type in ('table','view')").fetchall():
            cols = [r[1] for r in cur.execute('pragma table_info("%s")' % name)]
            try:
                n = cur.execute('select count(*) from "%s"' % name).fetchone()[0]
            except Exception as e:  # noqa: BLE001
                n = "ERR " + str(e)
            print("%s rows=%s cols=%s" % (name, n, ",".join(cols)))
        return
    sql = sys.argv[3]
    limit = int(sys.argv[4]) if len(sys.argv) > 4 else 50
    rows = cur.execute(sql).fetchmany(limit)
    for r in rows:
        print(" | ".join(mask(x) if x is not None else "" for x in r))


if __name__ == "__main__":
    main()
