#!/usr/bin/env python3
"""Checks that every cross-service call S.<Service>.<fn> in the server code
points at a function the target service defines. The service table is `any`
to avoid require cycles, so the type checker can't catch these."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent / "src" / "server" / "Services"
defined: dict[str, set[str]] = {}
for f in root.glob("*.luau"):
    text = f.read_text()
    names = set(re.findall(r"^function\s+" + f.stem + r"\.(\w+)", text, re.M))
    names |= set(re.findall(r"^" + f.stem + r"\.(\w+)\s*=", text, re.M))
    defined[f.stem] = names

problems = 0
for f in sorted(root.glob("*.luau")):
    for lineno, line in enumerate(f.read_text().splitlines(), 1):
        for service, fn in re.findall(r"\bS\.(\w+)\.(\w+)", line):
            if service not in defined:
                print(f"{f.name}:{lineno}: unknown service S.{service}")
                problems += 1
            elif fn not in defined[service]:
                print(f"{f.name}:{lineno}: S.{service}.{fn} is not defined in {service}.luau")
                problems += 1

print(f"{problems} problem(s)")
sys.exit(1 if problems else 0)
