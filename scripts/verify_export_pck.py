#!/usr/bin/env python3
"""Verify exported Godot PCK archives do not contain excluded project paths."""

import argparse
import pathlib
import re
import struct
import sys
import tempfile
import zipfile

PCK_MAGIC = b"GDPC"
PACK_DIR_ENCRYPTED = 1 << 0
SUPPORTED_VERSIONS = (2, 3, 4)

COMMON_FORBIDDEN_PREFIXES = (
    "gyms/",
    "tests/",
    "reports/",
    "addons/gdunit4/",
    "addons/map_editor/",
    "addons/rust_binary_updater/",
    "addons/theme_gen/",
)
SERVER_FORBIDDEN_PREFIXES = (
    "content/client/",
    "client/assets/",
)
SERVER_FORBIDDEN_REGEXES = (
    re.compile(r"^features/.+/client/"),
)
# Godot unconditionally packs project.godot config/icon and boot_splash/image
# after exclude_filter and customized_files run.
SERVER_ENGINE_BOOT_ALLOWLIST = frozenset({
    "client/assets/icons/branding/icon.svg",
    "client/assets/icons/branding/splash.png",
})


def read_exact(fh, size, label):
    data = fh.read(size)
    if len(data) != size:
        raise ValueError(f"{label}: unexpected EOF (wanted {size} bytes, got {len(data)})")
    return data


def parse_pck_stream(fh, pck_start, file_size, label):
    fh.seek(pck_start)
    magic = read_exact(fh, 4, label)
    if magic != PCK_MAGIC:
        raise ValueError(f"{label}: invalid PCK magic {magic!r} at offset {pck_start}")
    pack_version, ver_major, ver_minor, ver_patch, pack_flags, _file_base = struct.unpack(
        "<IIIIIQ", read_exact(fh, 28, label)
    )
    if pack_version not in SUPPORTED_VERSIONS:
        raise ValueError(f"{label}: unsupported PCK format version {pack_version}")
    if pack_flags & PACK_DIR_ENCRYPTED:
        raise ValueError(f"{label}: encrypted PCK directory is not supported")

    if pack_version == 2:
        read_exact(fh, 64, label)
        dir_offset = fh.tell()
    else:
        dir_base = struct.unpack("<Q", read_exact(fh, 8, label))[0]
        dir_offset = pck_start + dir_base

    if dir_offset < pck_start or dir_offset >= file_size:
        raise ValueError(f"{label}: directory offset {dir_offset} out of bounds (file size {file_size})")

    fh.seek(dir_offset)
    file_count = struct.unpack("<I", read_exact(fh, 4, label))[0]
    if file_count == 0:
        raise ValueError(f"{label}: PCK contains 0 files")

    paths = []
    for idx in range(file_count):
        path_len = struct.unpack("<I", read_exact(fh, 4, label))[0]
        if path_len == 0 or path_len > 65536:
            raise ValueError(f"{label}: invalid path length {path_len} at entry {idx}")
        raw_path = read_exact(fh, path_len, label)
        read_exact(fh, 36, label)  # offset(8) + size(8) + md5(16) + flags(4)
        paths.append(raw_path.rstrip(b"\x00").decode("utf-8"))

    return pack_version, (ver_major, ver_minor, ver_patch), paths


def parse_pck_file(file_path):
    label = str(file_path)
    file_size = file_path.stat().st_size
    if file_size < 32:
        raise ValueError(f"{label}: file too small ({file_size} bytes)")
    with file_path.open("rb") as fh:
        if fh.read(4) == PCK_MAGIC:
            return parse_pck_stream(fh, 0, file_size, label)
        fh.seek(file_size - 12)
        pck_size, tail_magic = struct.unpack("<Q4s", read_exact(fh, 12, label))
        if tail_magic != PCK_MAGIC:
            raise ValueError(f"{label}: no GDPC header or embedded trailer found")
        pck_start = file_size - 12 - pck_size
        if pck_start < 0:
            raise ValueError(f"{label}: invalid embedded PCK size {pck_size} (file size {file_size})")
        return parse_pck_stream(fh, pck_start, file_size, label)


def discover_pcks(target_path):
    results = []
    if target_path.is_file():
        if target_path.suffix.lower() == ".zip":
            with zipfile.ZipFile(target_path, "r") as zf:
                pck_members = sorted(
                    (info for info in zf.infolist() if info.filename.lower().endswith(".pck")),
                    key=lambda info: info.filename,
                )
                with tempfile.TemporaryDirectory() as tmpdir:
                    for info in pck_members:
                        extracted = pathlib.Path(zf.extract(info, tmpdir))
                        results.append((f"{target_path}!{info.filename}", *parse_pck_file(extracted)))
            return results
        results.append((str(target_path), *parse_pck_file(target_path)))
        return results

    pck_files = sorted(p for p in target_path.rglob("*") if p.is_file() and p.suffix.lower() == ".pck")
    if pck_files:
        for p in pck_files:
            results.append((str(p), *parse_pck_file(p)))
        return results

    zip_files = sorted(p for p in target_path.rglob("*") if p.is_file() and p.suffix.lower() == ".zip")
    for zp in zip_files:
        with zipfile.ZipFile(zp, "r") as zf:
            pck_members = sorted(
                (info for info in zf.infolist() if info.filename.lower().endswith(".pck")),
                key=lambda info: info.filename,
            )
            if pck_members:
                with tempfile.TemporaryDirectory() as tmpdir:
                    for info in pck_members:
                        extracted = pathlib.Path(zf.extract(info, tmpdir))
                        results.append((f"{zp}!{info.filename}", *parse_pck_file(extracted)))
    if results:
        return results

    for candidate in sorted(p for p in target_path.rglob("*") if p.is_file()):
        size = candidate.stat().st_size
        if size < 32:
            continue
        with candidate.open("rb") as fh:
            fh.seek(size - 4)
            if fh.read(4) == PCK_MAGIC:
                results.append((str(candidate), *parse_pck_file(candidate)))
    return results


def normalize_path(raw_path):
    norm = raw_path.replace("\\", "/")
    if norm[:6].lower() == "res://":
        norm = norm[6:]
    return norm.lstrip("/")


def check_forbidden(norm_path, preset):
    lowered = norm_path.lower()
    for prefix in COMMON_FORBIDDEN_PREFIXES:
        if lowered.startswith(prefix):
            return prefix
    if preset == "server":
        if lowered in SERVER_ENGINE_BOOT_ALLOWLIST:
            return None
        for prefix in SERVER_FORBIDDEN_PREFIXES:
            if lowered.startswith(prefix):
                return prefix
        for pattern in SERVER_FORBIDDEN_REGEXES:
            if pattern.match(lowered):
                return pattern.pattern
    return None


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Verify exported Godot PCK archives do not contain excluded project paths."
    )
    parser.add_argument("preset", help="Godot export preset name (e.g. win, linux, server, mac)")
    parser.add_argument("target", help="Exported output directory, .pck, executable, or macOS .zip")
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    target = pathlib.Path(args.target)
    preset = args.preset
    if not target.exists():
        print(f"ERROR: export output path does not exist: {target}", file=sys.stderr)
        return 1

    packs = discover_pcks(target)
    if not packs:
        print(f"ERROR: no PCK found under {target} for preset '{preset}'", file=sys.stderr)
        return 1

    total_files = 0
    leaks = []
    for label, pack_version, engine_ver, paths in packs:
        total_files += len(paths)
        ver_str = ".".join(str(x) for x in engine_ver)
        print(f"PCK check: {label} (format v{pack_version}, Godot {ver_str}, {len(paths)} files)")
        for path in paths:
            norm = normalize_path(path)
            rule = check_forbidden(norm, preset)
            if rule is not None:
                leaks.append((label, path, rule))

    if leaks:
        print(
            f"ERROR: found {len(leaks)} forbidden path(s) in '{preset}' export "
            f"(checked {total_files} files):",
            file=sys.stderr,
        )
        for label, path, rule in leaks:
            print(f"  LEAK [{rule}] {path} (in {label})", file=sys.stderr)
        return 1

    print(f"PCK boundary check passed for preset '{preset}': {total_files} files checked, 0 leaks.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print(f"ERROR: PCK verification failed: {exc}", file=sys.stderr)
        sys.exit(1)
