#!/usr/bin/env python3
"""Pin the native exception/guard handoff inventory for a future receipt cut.

This is a source audit, not a recovery gate. The strict PAC and guard fixtures
remain red until production owns and verifies every affected exception.
"""

from __future__ import annotations

from hashlib import sha256
import json
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parents[1]
REMOTE = (ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m").read_text()
THREAD = (ROOT / "EagleSources/kexploit/TaskRop/thread.m").read_text()
EXCEPTION = (ROOT / "EagleSources/kexploit/TaskRop/exc.m").read_text()

# The order is the order in RemoteCall.m. A source change must trigger review;
# do not silently infer that another sign/reply site has the same ownership.
SIGN_METHODS = (
    "doRemoteCallWithPendingException",
    "doRemoteCallInternalTimeout",
    "doRemoteCallInternalTimeout",
    "doRemoteCallInternalTimeout",
    "doRemoteCallSyncOnMainThread",
    "restoreTrojanThreadWithState",
    "initRemoteCallForProcess",
    "initRemoteCallForProcessIOS16",
)
SIGN_REPLIES = (
    "statereply(exc,&exc->threadState)",
    "statereply(&exc,&exc.threadState)",
    "statereply(&exc2,&exc2.threadState)",
    "statereply(&exc2,&restoreState)",
    "statereply(&exc,&_mainThreadOriginalState)",
    "statereply(&exc,state)",
    "statereply(&exc,&parkState)",
    "statereply(&exc,&parkState)",
)
GUARD_METHODS = (
    "initRemoteCallForProcess",
    "runFirstLandingPaciaProbeWithResult",
    "runFirstLandingPaciaProbeWithResult",
    "runFirstLandingPaciaProbeWithResult",
    "initRemoteCallForProcessIOS16",
    "initRemoteCallForProcessIOS16",
    "initRemoteCallForProcessIOS16",
)
GUARD_STAGES = (
    "non-ios16-first-exception",
    "first-landing-pacia-no-gadget",
    "first-landing-pacia-before-reply",
    "first-landing-pacia-before-restore",
    "timeout",
    "first-landing-inventory",
    "success",
)
INJECT_METHODS = (
    "initRemoteCallForProcess",
    "initRemoteCallForProcessIOS16",
    "initRemoteCallForProcessIOS16",
    "initRemoteCallForProcessIOS16",
)
INJECT_STAGES = (
    "non-ios16-candidate",
    "ios16-active-scan",
    "ios16-candidate",
    "ios16-inactive-fallback",
)


def line_at(source: str, offset: int) -> int:
    return source.count("\n", 0, offset) + 1


def methods(source: str) -> list[tuple[int, str]]:
    found = []
    for match in re.finditer(r"(?m)^-\s*\([^)\n]+\)\s*([A-Za-z_]\w*)", source):
        opening = source.find("{", match.end())
        terminator = source.find(";", match.end())
        # Interface declarations have a semicolon before any body brace.
        if opening >= 0 and (terminator < 0 or opening < terminator):
            found.append((match.start(), match.group(1)))
    return found


METHODS = methods(REMOTE)


def enclosing_method(offset: int) -> str:
    preceding = [name for start, name in METHODS if start < offset]
    assert preceding, f"Native call at line {line_at(REMOTE, offset)} lacks a method"
    return preceding[-1]


def compact(value: str) -> str:
    return re.sub(r"\s+", "", value)


def inventory() -> dict[str, object]:
    assert "MACH_MSG_TYPE_MOVE_SEND_ONCE" in EXCEPTION
    assert "MACH_RCV_MSG | MACH_RCV_TIMEOUT" in EXCEPTION
    assert "- (void)signState:(uint64_t)signingThread" in REMOTE
    assert "void clearguardexc(uint64_t thread)" in THREAD
    assert "static void rc_ios16_clear_guard_ast_from_cpu(" in REMOTE
    assert "signedPC = strippedPC;" in REMOTE
    assert "signedLR = strippedLR;" in REMOTE

    signs = list(re.finditer(r"\[self signState:\s*", REMOTE))
    guards = list(re.finditer(r"\bclearguardexc\s*\(", REMOTE))
    injections = list(re.finditer(r"\binjectguardexc\s*\(", REMOTE))
    cpu_clears = list(re.finditer(r"\brc_ios16_clear_guard_ast_from_cpu\s*\(", REMOTE))
    assert len(signs) == len(SIGN_METHODS) == len(SIGN_REPLIES)
    assert len(guards) == len(GUARD_METHODS) == len(GUARD_STAGES)
    assert len(cpu_clears) == 7, "Expected one CPU clear definition and six call sites"
    assert len(injections) == len(INJECT_METHODS) == len(INJECT_STAGES)

    sign_rows = []
    for index, match in enumerate(signs):
        offset = match.start()
        method = enclosing_method(offset)
        assert method == SIGN_METHODS[index], (index + 1, method)
        end = REMOTE.index("];", offset) + 2
        reply = re.search(r"\bstatereply\([^;]*?\)", REMOTE[end:end + 1500], re.S)
        assert reply, f"Missing reply after S{index + 1}"
        assert compact(reply.group()) == SIGN_REPLIES[index], (index + 1, reply.group())
        sign_rows.append({
            "id": f"S{index + 1}", "line": line_at(REMOTE, offset),
            "method": method, "next_reply": SIGN_REPLIES[index],
        })

    guard_rows = []
    for index, match in enumerate(guards):
        offset = match.start()
        method = enclosing_method(offset)
        assert method == GUARD_METHODS[index], (index + 1, method)
        preceding = REMOTE[max(0, offset - 240):offset]
        if index == 0:
            assert "rc_ios16_clear_guard_ast_from_cpu(" not in preceding
        else:
            assert re.search(r"rc_ios16_clear_guard_ast_from_cpu\([^;]+;\s*$", preceding, re.S), (
                index + 1, "CPU clear is no longer paired immediately before thread clear"
            )
            assert GUARD_STAGES[index] in preceding
        guard_rows.append({
            "id": f"G{index}", "line": line_at(REMOTE, offset),
            "method": method, "stage": GUARD_STAGES[index],
            "paired_cpu_clear": index != 0,
        })

    inject_rows = []
    for index, match in enumerate(injections):
        method = enclosing_method(match.start())
        assert method == INJECT_METHODS[index], (index + 1, method)
        inject_rows.append({
            "id": f"I{index + 1}", "line": line_at(REMOTE, match.start()),
            "method": method, "stage": INJECT_STAGES[index],
        })

    return {
        "kind": "source-inventory-not-recovery-proof",
        "remote_sha256": sha256(REMOTE.encode()).hexdigest(),
        "thread_sha256": sha256(THREAD.encode()).hexdigest(),
        "exception_sha256": sha256(EXCEPTION.encode()).hexdigest(),
        "sign_handoffs": sign_rows,
        "guard_clear_sites": guard_rows,
        "guard_injection_sites": inject_rows,
        "reply_right": "MACH_MSG_TYPE_MOVE_SEND_ONCE",
        "scope": "source inventory only; not a production or device recovery gate",
    }


def main() -> None:
    assert sys.argv[1:] in ([], ["--json"]), "usage: audit_native_exception_receipt_sites.py [--json]"
    result = inventory()
    if sys.argv[1:]:
        print(json.dumps(result, indent=2))
    else:
        print("INVENTORY ONLY: 8 sign/reply handoffs, 7 guard clears, 4 injections; "
              "no recovery proof")
        for row in (*result["sign_handoffs"], *result["guard_clear_sites"],
                    *result["guard_injection_sites"]):
            print(f"{row['id']} RemoteCall.m:{row['line']} {row['method']}")


if __name__ == "__main__":
    main()
