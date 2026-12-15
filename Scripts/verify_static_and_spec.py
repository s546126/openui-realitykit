#!/usr/bin/env python3
"""
Static & Conformance Verification Script for openui-realitykit.
1. Verifies zero `unsafe` Swift usage across all first-party Swift files.
2. Verifies `OpenUISpatialCore` has zero UIKit/AppKit/RealityKit/SwiftUI imports (pure Swift).
3. Verifies all visionOS-only APIs are strictly wrapped inside `#if os(visionOS)` guards.
4. Verifies balanced braces and `#if`/`#endif` blocks across every Swift file.
5. Verifies zero duplicate top-level public type definitions and zero private/internal leaks.
"""

import json
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent

UNSAFE_PATTERNS = [
    r"\bunsafeBitCast\b",
    r"\bUnsafePointer\b",
    r"\bUnsafeMutablePointer\b",
    r"\bUnsafeRawPointer\b",
    r"\bUnsafeMutableRawPointer\b",
    r"\bUnsafeBufferPointer\b",
    r"\bUnsafeMutableBufferPointer\b",
    r"\bwithUnsafe",
    r"\bUnmanaged\b",
]

VISIONOS_ONLY_APIS = [
    "HoverEffectComponent",
    "glassBackgroundEffect",
    ".ornament(",
    ".windowStyle(.volumetric)",
    ".hoverEffect(",
]

FORBIDDEN_LEAKS = [
    "AppModel",
    "buiTheme",
    "@gmail.com",
    "@icloud.com",
    "sk-live",
    "BEGIN PRIVATE KEY",
]


def check_swift_files():
    swift_files = sorted(REPO_ROOT.rglob("*.swift"))
    assert swift_files, "No Swift files found!"
    errors = []
    public_types = {}

    for path in swift_files:
        rel = path.relative_to(REPO_ROOT)
        text = path.read_text(encoding="utf-8")
        lines = text.splitlines()

        for pat in UNSAFE_PATTERNS:
            if re.search(pat, text):
                errors.append(f"[UNSAFE] {rel} matched forbidden pattern {pat}")

        for leak in FORBIDDEN_LEAKS:
            if leak in text:
                errors.append(f"[LEAK] {rel} contains forbidden string '{leak}'")

        if str(rel).startswith("Sources/OpenUISpatialCore/"):
            for forbidden_imp in ["import UIKit", "import AppKit", "import RealityKit", "import SwiftUI"]:
                if forbidden_imp in text:
                    errors.append(f"[PURITY] {rel} must not contain '{forbidden_imp}'")

        if_stack = []
        for lineno, line in enumerate(lines, 1):
            stripped = line.strip()
            if stripped.startswith("#if "):
                if_stack.append(stripped[4:].strip())
            elif stripped.startswith("#elseif "):
                if if_stack:
                    if_stack[-1] = stripped[8:].strip()
            elif stripped.startswith("#else"):
                if if_stack:
                    if_stack[-1] = "ELSE(" + if_stack[-1] + ")"
            elif stripped.startswith("#endif"):
                if not if_stack:
                    errors.append(f"[PREPROC] {rel}:{lineno} unmatched #endif")
                else:
                    if_stack.pop()

            if not stripped.startswith("//"):
                for api in VISIONOS_ONLY_APIS:
                    if api in stripped:
                        in_vision_guard = any("os(visionOS)" in c and not c.startswith("ELSE(") for c in if_stack)
                        if not in_vision_guard:
                            errors.append(f"[VISIONOS_GUARD] {rel}:{lineno} uses '{api}' outside #if os(visionOS)")

        if if_stack:
            errors.append(f"[PREPROC] {rel} unclosed #if block(s): {if_stack}")

        brace_depth = 0
        in_str = False
        esc = False
        for line in lines:
            i = 0
            while i < len(line):
                ch = line[i]
                if not in_str and ch == "/" and i + 1 < len(line) and line[i + 1] == "/":
                    break
                if in_str:
                    if esc:
                        esc = False
                    elif ch == "\\":
                        esc = True
                    elif ch == '"':
                        in_str = False
                else:
                    if ch == '"':
                        in_str = True
                    elif ch == "{":
                        brace_depth += 1
                    elif ch == "}":
                        brace_depth -= 1
                i += 1
        if brace_depth != 0:
            errors.append(f"[SYNTAX] {rel} unbalanced braces (delta={brace_depth})")

        for m in re.finditer(r"^public\s+(?:final\s+)?(?:indirect\s+)?(?:struct|class|enum|actor)\s+([A-Z][A-Za-z0-9_]*)", text, re.M):
            tname = m.group(1)
            if tname in public_types:
                errors.append(f"[SYMBOL] Duplicate public type '{tname}' in {rel} and {public_types[tname]}")
            else:
                public_types[tname] = str(rel)

    return swift_files, public_types, errors


def main():
    swift_files, public_types, errors = check_swift_files()
    print(f"Checked {len(swift_files)} Swift files, {len(public_types)} unique public types.")
    if errors:
        print("\nFAILURES:")
        for e in errors:
            print("  -", e)
        sys.exit(1)
    print("ALL STATIC, SECURITY, GUARD & SYMBOL CHECKS PASSED!")


if __name__ == "__main__":
    main()
