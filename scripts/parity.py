"""Checks docs/PARITY.md: every test it names as proof has to exist. Run by hand or before a release."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
tests = set()
for file in (root / "Tests").rglob("*.swift"):
    tests |= set(re.findall(r"func ([A-Za-z0-9_]+)", file.read_text()))
missing = [
    name
    for name in re.findall(r"`([a-z][A-Za-z0-9]{7,})`", (root / "docs/PARITY.md").read_text())
    if re.search(r"[a-z][A-Z]", name) and name not in tests
]
if missing:
    print("These tests don't exist:", ", ".join(missing))
    sys.exit(1)
print("Every test named in docs/PARITY.md exists.")
