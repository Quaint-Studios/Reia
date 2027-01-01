#!/usr/bin/env python3
"""Run a bounded single-threaded headless Godot project import for CI.

Temporarily disables multi-threaded asset importing and separate-thread 3D
physics in project.godot for the duration of the import pass, then restores
project.godot byte-for-byte on exit, timeout, or cancellation.
"""

import argparse
import os
import pathlib
import shutil
import signal
import subprocess
import sys
import time

IMPORT_SETTINGS = (
    ("editor", "import/use_multiple_threads", "false"),
    ("physics", "3d/run_on_separate_thread", "false"),
)


def set_project_setting(text, section, key, value):
    lines = text.splitlines()
    header = f"[{section}]"
    section_start = None
    for idx, line in enumerate(lines):
        if line.strip() == header:
            section_start = idx
            break

    assignment = f"{key}={value}"
    if section_start is None:
        while lines and lines[-1].strip() == "":
            lines.pop()
        if lines:
            lines.append("")
        lines.extend([header, "", assignment])
        return "\n".join(lines) + "\n"

    section_end = len(lines)
    for idx in range(section_start + 1, len(lines)):
        stripped = lines[idx].strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            section_end = idx
            break

    key_prefix = f"{key}="
    for idx in range(section_start + 1, section_end):
        if lines[idx].lstrip().startswith(key_prefix):
            lines[idx] = assignment
            return "\n".join(lines) + "\n"

    insert_at = section_end
    while insert_at > section_start + 1 and lines[insert_at - 1].strip() == "":
        insert_at -= 1
    lines.insert(insert_at, assignment)
    return "\n".join(lines) + "\n"


def apply_import_overrides(text):
    patched = text
    for section, key, value in IMPORT_SETTINGS:
        patched = set_project_setting(patched, section, key, value)
    return patched


def terminate_process_tree(proc):
    if proc.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(
            ["taskkill", "/PID", str(proc.pid), "/T", "/F"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        return

    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            return
        proc.wait(timeout=5)


def install_signal_handlers():
    def handle_signal(signum, _frame):
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGINT, handle_signal)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, handle_signal)


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Run a bounded single-threaded headless Godot project import."
    )
    parser.add_argument("project_path", help="Path to the Godot project directory")
    parser.add_argument(
        "--godot",
        default="godot",
        help="Path or command name for the Godot binary (default: godot)",
    )
    parser.add_argument(
        "--timeout",
        type=int,
        default=300,
        help="Timeout in seconds for headless import (default: 300)",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="Pass --verbose to Godot during import",
    )
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    if args.timeout <= 0:
        print("ERROR: --timeout must be a positive integer", file=sys.stderr)
        return 2

    project_dir = pathlib.Path(args.project_path).resolve()
    project_file = project_dir / "project.godot"
    if not project_file.is_file():
        print(f"ERROR: project.godot not found at {project_file}", file=sys.stderr)
        return 1

    godot_bin = args.godot
    if not pathlib.Path(godot_bin).is_file():
        resolved = shutil.which(godot_bin)
        if resolved is None:
            print(f"ERROR: Godot executable not found: {godot_bin}", file=sys.stderr)
            return 1
        godot_bin = resolved

    original_bytes = project_file.read_bytes()
    original_text = original_bytes.decode("utf-8")
    patched_text = apply_import_overrides(original_text)

    cmd = [godot_bin, "--headless"]
    if args.verbose:
        cmd.append("--verbose")
    cmd.extend(["--path", str(project_dir), "--import"])

    install_signal_handlers()
    proc = None
    started = time.monotonic()
    print(
        f"Running single-threaded headless Godot import: {' '.join(cmd)} "
        f"(timeout={args.timeout}s)",
        flush=True,
    )
    try:
        project_file.write_bytes(patched_text.encode("utf-8"))
        popen_kwargs = {}
        if os.name != "nt":
            popen_kwargs["start_new_session"] = True
        proc = subprocess.Popen(cmd, **popen_kwargs)
        exit_code = proc.wait(timeout=args.timeout)
    except subprocess.TimeoutExpired:
        if proc is not None:
            terminate_process_tree(proc)
        elapsed = time.monotonic() - started
        print(
            f"ERROR: Godot headless import timed out after {elapsed:.1f}s "
            f"(limit {args.timeout}s).",
            file=sys.stderr,
            flush=True,
        )
        return 124
    except BaseException:
        if proc is not None:
            terminate_process_tree(proc)
        raise
    finally:
        project_file.write_bytes(original_bytes)

    elapsed = time.monotonic() - started
    if exit_code != 0:
        print(
            f"ERROR: Godot headless import exited with code {exit_code} "
            f"after {elapsed:.1f}s.",
            file=sys.stderr,
            flush=True,
        )
        return exit_code

    dot_godot = project_dir / ".godot"
    if not dot_godot.is_dir():
        print(
            f"ERROR: Godot import exited 0 but {dot_godot} was not created.",
            file=sys.stderr,
            flush=True,
        )
        return 1

    print(
        f"Godot headless import completed cleanly in {elapsed:.1f}s.",
        flush=True,
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as exc:
        print(f"ERROR: Godot headless import failed: {exc}", file=sys.stderr)
        sys.exit(1)
