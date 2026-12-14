#!/usr/bin/env python3
"""Compile and exercise the EXC_GUARD offset assignments in offsets.m.

The generated C retains every assignment to the four exception offsets and
its enclosing if conditions from offsets_init(). It intentionally omits
unrelated kernel offsets and never writes to a device.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import tempfile
from dataclasses import dataclass, field
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
OFFSETS = ROOT / "EagleSources/kexploit/offsets.m"
THREAD = ROOT / "EagleSources/kexploit/TaskRop/thread.m"
TARGETS = (
    "off_thread_guard_exc_info_code",
    "off_thread_mach_exc_info_code",
    "off_thread_mach_exc_info_os_reason",
    "off_thread_mach_exc_info_exception_type",
    "off_thread_ast",
)
TARGET_RE = re.compile(r"^\s*(" + "|".join(TARGETS) + r")\s*=\s*[^;]+;\s*$")
IF_RE = re.compile(r"^\s*if\s*\((.*)\)\s*\{\s*$")
FLAG_RE = re.compile(r"(?:bool\s+isA\w+|gIsA18Above)\s*=.*?;", re.S)
CPU_RE = re.compile(r"CPUFAMILY_ARM_[A-Z0-9_]+")
SAMPLES = {
    "A10": "CPUFAMILY_ARM_HURRICANE",
    "A12/baseline": None,
    "A13": "CPUFAMILY_ARM_LIGHTNING_THUNDER",
    "A14/M1": "CPUFAMILY_ARM_FIRESTORM_ICESTORM",
    "A15": "CPUFAMILY_ARM_BLIZZARD_AVALANCHE",
    "A16": "CPUFAMILY_ARM_EVEREST_SAWTOOTH",
    "A17": "CPUFAMILY_ARM_COLL",
    "A18": "CPUFAMILY_ARM_TUPAI",
}
VERSIONS = ("16.0.0", "17.0.0", "17.1.0", "17.4.0", "18.0.0", "18.1.0",
            "18.3.0", "18.4.0", "18.4.1", "18.5.0", "18.5.1", "18.6.0",
            "18.6.2", "18.7.1", "26.0.0", "26.0.1")


@dataclass
class Block:
    condition: str | None = None
    children: list[Block | str] = field(default_factory=list)

    def render(self, indent: int = 4) -> list[str]:
        if not self.children:
            return []
        pad = " " * indent
        lines = [pad + "if (" + self.condition + ") {"] if self.condition else []
        for child in self.children:
            if isinstance(child, Block):
                lines.extend(child.render(indent + 4 if self.condition else indent))
            else:
                lines.append((pad + "    " if self.condition else pad) + child)
        if self.condition:
            lines.append(pad + "}")
        return lines


def function_body(source: str, signature: str) -> str:
    start = source.index(signature) + len(signature)
    depth = 1
    for index in range(start, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index]
    raise AssertionError("offsets_init braces are unbalanced")


def extract_assignments(body: str) -> tuple[list[str], list[str]]:
    """Retain source assignments and ancestor conditions; reject unknown syntax."""
    root = Block()
    stack = [root]
    found: list[str] = []
    for line_number, line in enumerate(body.splitlines(), 1):
        stripped = line.strip()
        match = IF_RE.fullmatch(line)
        if match:
            stack.append(Block(match.group(1)))
        elif stripped == "}":
            if len(stack) == 1:
                raise AssertionError(f"unexpected closing brace at relative line {line_number}")
            closed = stack.pop()
            if closed.children:
                stack[-1].children.append(closed)
        elif stripped == "} else {":
            if len(stack) == 1:
                raise AssertionError(f"unexpected else at relative line {line_number}")
            closed = stack.pop()
            if closed.children:
                stack[-1].children.append(closed)
            # The current source has no exception offset assignment in an else.
            stack.append(Block("!" + "(" + closed.condition + ")"))
        elif TARGET_RE.fullmatch(line):
            found.append(stripped)
            stack[-1].children.append(stripped)
        elif any(re.search(r"\b" + name + r"\b", line) for name in TARGETS):
            raise AssertionError(f"unsupported exception offset assignment: {stripped}")
        elif "{" in stripped or "}" in stripped:
            raise AssertionError(f"unsupported control flow at relative line {line_number}: {stripped}")
    if len(stack) != 1:
        raise AssertionError("offsets_init block extraction is unbalanced")
    all_assignments = [match.group(0).strip() for match in re.finditer(
        r"(?m)^\s*(?:" + "|".join(TARGETS) + r")\s*=\s*[^;]+;\s*$", body
    )]
    if found != all_assignments or not found:
        raise AssertionError("exception offset assignment extraction is incomplete")
    return root.render(), found


def build_harness(source: str) -> tuple[str, int]:
    body = function_body(source, "void offsets_init(void) {")
    assignments, found = extract_assignments(body)
    flags_start = body.index("bool isA10")
    flags_end = body.index("gIsA18Above", flags_start)
    flags_end = body.index(";", flags_end) + 1
    flags = body[flags_start:flags_end]
    parsed_flags = FLAG_RE.findall(flags)
    if len(parsed_flags) != 6:
        raise AssertionError("CPU family branch definitions changed")
    cpu_names = sorted(set(CPU_RE.findall(flags)))
    if "CPUFAMILY_ARM_HURRICANE" not in cpu_names or "CPUFAMILY_ARM_TUPAI" not in cpu_names:
        raise AssertionError("expected CPU families are missing")
    cpu_defs = [f"#define {name} {index}" for index, name in enumerate(cpu_names, 1)]
    generated = "\n".join([
        "#include <stdbool.h>",
        "#include <stdint.h>",
        "#include <stdio.h>",
        "#include <stdlib.h>",
        *cpu_defs,
        "static int major_version, minor_version, patch_version;",
        "static bool version_ge(const char *target) {",
        "  int major = 0, minor = 0, patch = 0;",
        "  if (sscanf(target, \"%d.%d.%d\", &major, &minor, &patch) < 1) exit(2);",
        "  if (major_version != major) return major_version > major;",
        "  if (minor_version != minor) return minor_version > minor;",
        "  return patch_version >= patch;",
        "}",
        "#define SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(v) version_ge(v)",
        "#define SYSTEM_VERSION_LESS_THAN(v) (!version_ge(v))",
        "int main(int argc, char **argv) {",
        "  if (argc != 3 || sscanf(argv[1], \"%d.%d.%d\", &major_version, &minor_version, &patch_version) < 2) return 2;",
        "  int cpuFamily = atoi(argv[2]);",
        "  bool gIsA18Above = false;",
        *(f"  uint32_t {name} = 0;" for name in TARGETS),
        flags,
        "  bool isIOS16 = SYSTEM_VERSION_LESS_THAN(\"17.0\");",
        "  (void)isA16Above; (void)isIOS16;",
        *[line.replace('@"', '"') for line in assignments],
        "  printf(\"" + " ".join(["%u"] * len(TARGETS)) + "\\n\", " + ", ".join(TARGETS) + ");",
        "  return 0;",
        "}",
    ])
    return generated, len(found)


def verify_thread_writer(source: str) -> None:
    for name in TARGETS[1:]:
        if not re.search(r"(?:ds_kwrite32|ds_kwrite64)\(thread \+ " + name + r"\b", source):
            raise AssertionError(f"thread writer no longer uses {name}")
    if 'SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"18.4")' not in source:
        raise AssertionError("EXC_GUARD writer version transition changed")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strict", action="store_true", help="fail on every geometry anomaly, including the characterized A10 case")
    args = parser.parse_args()
    source = OFFSETS.read_text()
    verify_thread_writer(THREAD.read_text())
    harness, count = build_harness(source)
    cpu_names = sorted(set(CPU_RE.findall(harness)))
    cpu_ids = {name: str(index) for index, name in enumerate(cpu_names, 1)}
    anomalies = []
    with tempfile.TemporaryDirectory(prefix="eagle-guard-offsets-") as temp:
        c_file = Path(temp) / "matrix.c"
        binary = Path(temp) / "matrix"
        c_file.write_text(harness)
        subprocess.run(["clang", "-std=c11", "-Wall", "-Wextra", "-Werror", "-Wno-unused-variable",
                        str(c_file), "-o", str(binary)], check=True)
        print(f"Compiled {count} actual exception offset assignments from {OFFSETS.relative_to(ROOT)}")
        print("version  family        legacy       code   reason type  ast    geometry")
        for version in VERSIONS:
            for family, cpu_name in SAMPLES.items():
                cpu_id = cpu_ids[cpu_name] if cpu_name else "999"
                result = subprocess.run([str(binary), version, cpu_id], check=True, capture_output=True, text=True)
                legacy, code, reason, kind, ast = map(int, result.stdout.split())
                modern = tuple(map(int, version.split('.'))) >= (18, 4, 0)
                aligned = code % 8 == 0 and reason == code - 8 and kind == code - 4
                state = "ok" if not modern or aligned else "MISMATCH"
                print(f"{version:<8} {family:<13} 0x{legacy:08x} 0x{code:03x} 0x{reason:03x} 0x{kind:03x} 0x{ast:03x}  {state}")
                if modern and not aligned:
                    anomalies.append((version, family, code, reason, kind))
                if not modern and legacy == 0:
                    raise AssertionError(f"legacy offset missing: {version} {family}")
    expected = {(version, "A10") for version in ("18.4.0", "18.4.1", "18.5.0", "18.5.1")}
    actual = {(version, family) for version, family, *_ in anomalies}
    if actual != expected:
        raise AssertionError(f"guard geometry changed: expected {expected}, observed {actual}")
    print("Characterized anomaly: A10 iOS 18.4/18.5 has code=0x358 but reason/type=0x320/0x324.")
    print("Synthetic source-path matrix only; it does not establish the kernel ABI or device support.")
    return 1 if args.strict and anomalies else 0


if __name__ == "__main__":
    raise SystemExit(main())
