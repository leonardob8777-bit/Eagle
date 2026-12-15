"""Select an explicitly named, already booted iPhone Simulator for fixture QA.

No lifecycle action is taken here. Callers must only shut down/delete devices
they created themselves, never a simulator selected through the environment.
"""

import json
import os
import subprocess
import uuid
from typing import Optional


def shared_simulator(expected_runtime: str) -> Optional[str]:
    requested = os.environ.get("EAGLE_TEST_SIMULATOR")
    if not requested:
        return None
    try:
        device = str(uuid.UUID(requested)).upper()
    except ValueError as error:
        raise ValueError("EAGLE_TEST_SIMULATOR must be a Simulator UUID") from error
    output = subprocess.check_output(
        ["xcrun", "simctl", "list", "devices", "booted", "-j"],
        text=True, timeout=15,
    )
    candidates = json.loads(output).get("devices", {}).get(expected_runtime, [])
    if not any(
        item.get("udid", "").upper() == device
        and item.get("state") == "Booted"
        and item.get("isAvailable") is True
        and item.get("deviceTypeIdentifier", "").startswith(
            "com.apple.CoreSimulator.SimDeviceType.iPhone-"
        )
        for item in candidates
    ):
        raise RuntimeError(
            "EAGLE_TEST_SIMULATOR must name a booted, available iPhone "
            f"with runtime {expected_runtime}"
        )
    return device
