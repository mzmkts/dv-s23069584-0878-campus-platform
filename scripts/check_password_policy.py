"""CI gate: the password policy endpoint must enforce THIS project's variant.

Variant: password_min_length = 16, password_require_symbol = no.
Exit code 1 if a weak password is accepted or a strong one is rejected.
"""

import os
import sys
import tempfile

# configure the app exactly like production does (variant values)
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
os.environ.update(
    {
        "SECRET_KEY": "ci-only-" + "x" * 40,
        "DB_URL": "sqlite://",
        "STORAGE_BACKEND": "local",
        "BUCKET": tempfile.mkdtemp(),
        "PASSWORD_MIN_LENGTH": "16",
        "PASSWORD_REQUIRE_SYMBOL": "false",
    }
)

from fastapi.testclient import TestClient  # noqa: E402

from app.main import create_app  # noqa: E402

WEAK = {
    "too short (15 chars)": "Abcdefghijkl1Zq",
    "no uppercase": "abcdefghijklmn1zq",
    "no digit": "AbcdefghijklmnOZq",
    "common password": "password",
    "empty": "",
}
STRONG = {
    "16 chars, no symbol (allowed by variant)": "Abcdefghijklm1Zq",
    "long with symbol": "Str0ng-Passw0rd-2026!",
}

failed = False
with TestClient(create_app()) as client:
    for name, pw in WEAK.items():
        ok = client.post("/api/admin/check-password", json={"password": pw}).json()["ok"]
        print(f"{'FAIL' if ok else 'ok  '} weak   accepted={ok!s:5} {name}")
        failed |= ok
    for name, pw in STRONG.items():
        ok = client.post("/api/admin/check-password", json={"password": pw}).json()["ok"]
        print(f"{'ok  ' if ok else 'FAIL'} strong accepted={ok!s:5} {name}")
        failed |= not ok

sys.exit(1 if failed else 0)
