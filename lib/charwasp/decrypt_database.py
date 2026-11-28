"""Export an authenticated SQLCipher database; credentials arrive only on stdin."""
import json
import re
import sys
from pathlib import Path
from sqlcipher3 import dbapi2 as sqlite


def main():
    request = json.load(sys.stdin)
    if not re.fullmatch(r"[0-9a-fA-F]{64}", request["key"]):
        raise ValueError("Invalid database key")
    target = Path(request["output"])
    target.unlink(missing_ok=True)
    try:
        with sqlite.connect(request["input"]) as connection:
            connection.execute('PRAGMA key = "x\'%s\'"' % request["key"])
            connection.execute("SELECT count(*) FROM sqlite_master").fetchone()
            connection.execute("ATTACH DATABASE ? AS exported KEY ''", (str(target),))
            connection.execute("SELECT sqlcipher_export('exported')").fetchone()
            connection.execute("DETACH DATABASE exported")
    except Exception:
        target.unlink(missing_ok=True)
        # Do not print SQL or credentials from exceptions.
        sys.exit("Database decryption failed")


if __name__ == "__main__":
    main()
