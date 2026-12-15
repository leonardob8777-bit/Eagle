#!/usr/bin/env python3
"""Source-anchored counterexample for first-exception thread attribution.

This is a laboratory witness of an ambiguity in the current transport, not a
production recovery gate or a claim about a particular device execution.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]
REMOTE = (ROOT / "EagleSources/kexploit/TaskRop/RemoteCall.m").read_text()
EXC_H = (ROOT / "EagleSources/kexploit/TaskRop/exc.h").read_text()


def body_between(source: str, start: str, end: str) -> str:
    start_at = source.index(start)
    end_at = source.index(end, start_at + len(start))
    return source[start_at:end_at]


def anchor_current_transport() -> None:
    message = body_between(EXC_H, "typedef struct {", "} excmsg;")
    assert "mach_msg_header_t       Head;" in message
    assert "arm_thread_state64_internal    threadState;" in message
    assert not re.search(
        r"\b(?:thread(?:_id|_port|_identity)?|ctid)\s*;", message
    )

    init = body_between(
        REMOTE,
        "- (int)initRemoteCallForProcessIOS16",
        "    if (g_rc_ios16_first_landing_pacia_enabled)",
    )
    assert 'strcmp(process, "launchd") == 0 ? 8 : 1' in init
    assert "EXC_GUARD_ENCODE_TARGET(guardCode, 0xf503ULL)" in init
    assert "[self setExceptionPortOnThread:firstExceptionPort forThread:currThread" in init
    assert "injectguardexc(currThread, guardCode)" in init
    assert "[_threadList addObject:@(currThread)]" in init
    assert "g_rc_ios16_last_active_injected_thread = 0;" in init
    assert "rc_ios16_wait_first_exception(firstExceptionPort, &exc, process, _threadList)" in init
    assert "_trojanThreadAddr = g_rc_ios16_last_active_injected_thread;" in init
    selection = body_between(
        init,
        "    if (g_rc_ios16_last_active_injected_thread) {",
        "    memcpy(&_originalState, &exc.threadState",
    )
    assert "exc.threadState" not in selection
    assert "exc.codeFirst" not in selection

    wait = body_between(
        REMOTE,
        "static BOOL rc_ios16_wait_first_exception(",
        "static void rc_append_exception_state_inventory(",
    )
    received_at = wait.index("if (waitexc(excport, exc, sliceTimeoutMs, false))")
    returned_at = wait.index("return YES;", received_at)
    propagated_at = wait.index("rc_ios16_propagate_active_injected_threads(threads", returned_at)
    assert received_at < returned_at < propagated_at

    propagate = body_between(
        REMOTE,
        "static BOOL rc_ios16_propagate_active_injected_threads(",
        "static BOOL rc_ios16_wait_first_exception(",
    )
    assert "g_rc_ios16_last_active_injected_thread = thread;" in propagate


@dataclass(frozen=True)
class Candidate:
    address: int
    guard_code: int
    receive_port: int


@dataclass(frozen=True)
class VisibleMessage:
    receive_port: int
    reply_right_name: int
    guard_code: int
    state: bytes


def visible_message(candidate: Candidate, state_marker: int) -> VisibleMessage:
    # A send-once reply right is an opaque name. Neither that name nor the
    # state message carries a prior mapping to a prepared candidate thread.
    return VisibleMessage(
        receive_port=candidate.receive_port,
        reply_right_name=0x900,
        guard_code=candidate.guard_code,
        state=bytes([state_marker]) * 272,
    )


def witness() -> None:
    shared_port = 0x500
    shared_guard_code = 0xF503
    first = Candidate(0x100000, shared_guard_code, shared_port)
    second = Candidate(0x200000, shared_guard_code, shared_port)

    # Round 0 times out and observes the second candidate active. Before the
    # next wait returns, either candidate may produce the first exception.
    last_active_injected_thread = second.address
    from_first = visible_message(first, 1)
    from_second = visible_message(second, 2)
    assert from_first.state != from_second.state
    assert from_first.receive_port == from_second.receive_port
    assert from_first.guard_code == from_second.guard_code

    # The existing post-wait selection uses the last active observation in
    # both possible executions. It is wrong in one of the two executions.
    attributed_first = last_active_injected_thread
    attributed_second = last_active_injected_thread
    assert attributed_first != first.address
    assert attributed_second == second.address


if __name__ == "__main__":
    anchor_current_transport()
    witness()
    print(
        "PASS: current iOS 16 multi-candidate selection ignores distinct "
        "first-exception states and can attribute the first candidate to a "
        "stale last-active candidate. Laboratory counterexample only."
    )
