#!/usr/bin/env python3
"""Checks the string contracts between server and client that the type
checker can't see, because they travel as plain strings over remotes:

  * every remote used is declared in Net.luau with the right kind, and every
    declared remote is used on both sides
  * every MatchEvent the server sends is handled by the client, and the other
    way round
  * every FX kind (and ability visual kind) the server emits has a client
    handler, and the other way round
  * every attribute the client reads is set somewhere on the server or in the
    shared map builder

Exits 1 on any problem."""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent / "src"
SERVER = ROOT / "server"
CLIENT = ROOT / "client"
SHARED = ROOT / "shared"
NET = SHARED / "Net.luau"

problems: list[str] = []


def files(folder: pathlib.Path) -> list[pathlib.Path]:
    return sorted(folder.rglob("*.luau"))


def text_of(folder: pathlib.Path, exclude: pathlib.Path | None = None) -> str:
    return "\n".join(f.read_text() for f in files(folder) if f != exclude)


server_src = text_of(SERVER)
client_src = text_of(CLIENT)
shared_src = text_of(SHARED, exclude=NET)

# --- remotes -----------------------------------------------------------------
net = NET.read_text()


def declared_list(table_name: str) -> list[str]:
    m = re.search(r"local " + table_name + r" = \{(.*?)\n\}", net, re.S)
    if not m:
        problems.append(f"Net.luau: could not find the {table_name} list")
        return []
    return re.findall(r'"(\w+)"', m.group(1))


declared: dict[str, str] = {}
for name in declared_list("EVENTS"):
    declared[name] = "event"
for name in declared_list("UNRELIABLE"):
    declared[name] = "unreliable"
for name in declared_list("FUNCTIONS"):
    declared[name] = "func"

REMOTE_USE = re.compile(r'Net\.(event|unreliable|func)\("(\w+)"\)')


def remote_uses(src: str) -> set[tuple[str, str]]:
    return set(REMOTE_USE.findall(src))


uses = {"server": remote_uses(server_src), "client": remote_uses(client_src), "shared": remote_uses(shared_src)}
for side, found in uses.items():
    for kind, name in sorted(found):
        if name not in declared:
            problems.append(f"remote {name!r} used on the {side} but not declared in Net.luau")
        elif declared[name] != kind:
            problems.append(f"remote {name!r} is declared as {declared[name]} but the {side} asks for Net.{kind}")
for name in sorted(declared):
    for side in ("server", "client"):
        if not any(n == name for _, n in uses[side]):
            problems.append(f"remote {name!r} is declared but never used on the {side}")

# --- match events ----------------------------------------------------------
SEND = re.compile(r'\b(?:Match\.(?:send|broadcast|broadcastSquad)|matchEvent:FireClient|matchEvent:FireAllClients)\(([^\n]*)')
sent: set[str] = set()
for args in SEND.findall(server_src):
    m = re.search(r'"(\w+)"', args)
    if m:
        sent.add(m.group(1))
handled = set(re.findall(r'\bname == "(\w+)"', client_src))
for name in sorted(sent - handled):
    problems.append(f"MatchEvent {name!r} is sent by the server but no client code handles it")
for name in sorted(handled - sent):
    problems.append(f"MatchEvent {name!r} is handled on the client but the server never sends it")

# --- FX kinds ----------------------------------------------------------------
fx_sent = set(re.findall(r'\bFx\.emit(?:To)?\((?:[^,"()]+,\s*)?"(\w+)"', server_src))
effects = (CLIENT / "Controllers" / "EffectsController.luau").read_text()
fx_handled = set(re.findall(r'\bkind == "(\w+)"', effects))
ability_sent = set(re.findall(r'Fx\.emit\("ability",\s*\{\s*kind = "(\w+)"', server_src))
for name in sorted(fx_sent - fx_handled):
    problems.append(f"FX kind {name!r} is emitted by the server but EffectsController ignores it")
for name in sorted(ability_sent - fx_handled):
    problems.append(f"ability FX {name!r} is emitted by the server but EffectsController ignores it")
for name in sorted(fx_handled - fx_sent - ability_sent):
    problems.append(f"EffectsController handles FX kind {name!r} that the server never emits")

# --- attributes ------------------------------------------------------------
READS = [
    r'GetAttribute\("(\w+)"\)',
    r'GetAttributeChangedSignal\("(\w+)"\)',
    r'State\.(?:num|my|myNum)\("(\w+)"\)',
    r'State\.attr\([^,()]+,\s*"(\w+)"\)',
    r'\battr\([^,()]+,\s*"(\w+)"\)',
]
read: set[str] = set()
for pattern in READS:
    read |= set(re.findall(pattern, client_src))
written = set(re.findall(r'SetAttribute\("(\w+)"', server_src + "\n" + shared_src + "\n" + client_src))
# attributes written through a variable name (stateFolder:SetAttribute(key, v))
for key in re.findall(r'(\w+)\s*=\s*[^\n]*--\s*attr', server_src):
    written.add(key)
for name in sorted(read - written):
    problems.append(f"attribute {name!r} is read on the client but nothing ever sets it")

for p in problems:
    print(p)
print(f"{len(problems)} problem(s)")
sys.exit(1 if problems else 0)
