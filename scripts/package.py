#!/usr/bin/env python3
"""Build and verify the deterministic Factorio Mod Portal release archive."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import struct
import sys
import tempfile
import zipfile
import zlib


ALLOWLIST = (
    "info.json",
    "control.lua",
    "geometry.lua",
    "LICENSE",
    "changelog.txt",
    "thumbnail.png",
    "locale/en/space-platform-blueprint-helper.cfg",
)
MANIFEST_KEYS = {
    "name",
    "version",
    "title",
    "author",
    "factorio_version",
    "dependencies",
    "description",
    "homepage",
}
FIXED_TIME = (1980, 1, 1, 0, 0, 0)
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
NAME_RE = re.compile(r"[a-z0-9][a-z0-9-]*\Z")
VERSION_RE = re.compile(r"(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\Z")
CHANGELOG_VERSION_RE = re.compile(r"Version: ([0-9]+\.[0-9]+\.[0-9]+)\Z")
CHANGELOG_CATEGORY_RE = re.compile(r"  [^ ].*:\Z")
CHANGELOG_ENTRY_RE = re.compile(r"    - .+\Z")
CHANGELOG_CONTINUATION_RE = re.compile(r"      \S.*\Z")
CHANGELOG_SEPARATOR = "-" * 99


class PackageError(RuntimeError):
    """A release package violates the repository policy."""


def load_manifest(data: bytes) -> dict[str, object]:
    try:
        manifest = json.loads(data.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise PackageError(f"invalid info.json: {error}") from error

    if not isinstance(manifest, dict):
        raise PackageError("info.json must contain one JSON object")
    if set(manifest) != MANIFEST_KEYS:
        missing = sorted(MANIFEST_KEYS - set(manifest))
        unexpected = sorted(set(manifest) - MANIFEST_KEYS)
        raise PackageError(f"info.json keys violate policy; missing={missing}, unexpected={unexpected}")

    for key in ("name", "version", "title", "author", "factorio_version", "description", "homepage"):
        if not isinstance(manifest[key], str) or not manifest[key].strip():
            raise PackageError(f"info.json {key!r} must be a non-empty string")

    name = str(manifest["name"])
    version = str(manifest["version"])
    if not NAME_RE.fullmatch(name):
        raise PackageError(f"unsafe mod name: {name!r}")
    if not VERSION_RE.fullmatch(version):
        raise PackageError(f"version must be numeric MAJOR.MINOR.PATCH: {version!r}")
    version_parts = tuple(int(part) for part in version.split("."))
    if version_parts == (0, 0, 0) or any(part > 65535 for part in version_parts):
        raise PackageError(f"version components must be 0..65535 and not all zero: {version!r}")
    if manifest["factorio_version"] != "2.1":
        raise PackageError("factorio_version must be exactly '2.1'")
    if manifest["dependencies"] != ["base >= 2.1.12", "space-age"]:
        raise PackageError("dependencies must be exactly ['base >= 2.1.12', 'space-age']")
    if manifest["homepage"] != "https://github.com/Weldawadyathink/space-platform-blueprint-helper":
        raise PackageError("homepage does not match the canonical source URL")
    return manifest


def newest_changelog_version(data: bytes) -> str:
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        raise PackageError(f"changelog.txt is not UTF-8: {error}") from error

    lines = text.splitlines()
    if not lines:
        raise PackageError("changelog.txt is empty")

    versions: list[str] = []
    index = 0
    while index < len(lines):
        if lines[index] != CHANGELOG_SEPARATOR:
            raise PackageError(f"changelog line {index + 1} must be exactly 99 dashes")
        if index + 1 >= len(lines):
            raise PackageError("changelog separator must be followed by a version")

        version_match = CHANGELOG_VERSION_RE.fullmatch(lines[index + 1])
        if version_match is None:
            raise PackageError(f"changelog line {index + 2} must be 'Version: X.Y.Z'")
        version = version_match.group(1)
        if version in versions:
            raise PackageError(f"changelog version is repeated: {version}")
        versions.append(version)
        index += 2

        saw_date = False
        saw_category = False
        saw_entry = False
        while index < len(lines) and lines[index] != CHANGELOG_SEPARATOR:
            line = lines[index]
            line_number = index + 1
            if "\t" in line or line.rstrip(" ") != line:
                raise PackageError(f"changelog line {line_number} contains a tab or trailing whitespace")
            if line == "":
                index += 1
                continue
            if line.startswith("Date: "):
                if saw_date or saw_category or saw_entry or line == "Date: ":
                    raise PackageError(f"invalid Date line at changelog line {line_number}")
                saw_date = True
            elif CHANGELOG_CATEGORY_RE.fullmatch(line):
                saw_category = True
                saw_entry = False
            elif CHANGELOG_ENTRY_RE.fullmatch(line):
                if not saw_category:
                    raise PackageError(f"changelog entry has no category at line {line_number}")
                saw_entry = True
            elif CHANGELOG_CONTINUATION_RE.fullmatch(line):
                if not saw_entry:
                    raise PackageError(f"changelog continuation has no entry at line {line_number}")
            else:
                raise PackageError(f"invalid changelog formatting at line {line_number}: {line!r}")
            index += 1

        if not saw_category or not saw_entry:
            raise PackageError(f"changelog version {version} must contain a category and entry")

    return versions[0]


def png_dimensions(data: bytes) -> tuple[int, int]:
    if not data.startswith(PNG_SIGNATURE):
        raise PackageError("thumbnail.png has an invalid PNG signature")

    offset = len(PNG_SIGNATURE)
    dimensions: tuple[int, int] | None = None
    saw_image_data = False
    saw_end = False
    chunk_index = 0

    while offset < len(data):
        if offset + 12 > len(data):
            raise PackageError("thumbnail.png has a truncated PNG chunk")
        length = struct.unpack_from(">I", data, offset)[0]
        chunk_type = data[offset + 4 : offset + 8]
        chunk_end = offset + 12 + length
        if chunk_end > len(data):
            raise PackageError("thumbnail.png has a truncated PNG chunk payload")

        chunk_data = data[offset + 8 : offset + 8 + length]
        expected_crc = struct.unpack_from(">I", data, offset + 8 + length)[0]
        actual_crc = zlib.crc32(chunk_type + chunk_data) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            raise PackageError(f"thumbnail.png has an invalid {chunk_type!r} chunk CRC")

        if chunk_index == 0:
            if chunk_type != b"IHDR" or length != 13:
                raise PackageError("thumbnail.png must begin with a 13-byte IHDR chunk")
            dimensions = struct.unpack(">II", chunk_data[:8])
        elif chunk_type == b"IHDR":
            raise PackageError("thumbnail.png contains more than one IHDR chunk")

        if chunk_type == b"IDAT":
            saw_image_data = True
        elif chunk_type == b"IEND":
            if length != 0 or chunk_end != len(data):
                raise PackageError("thumbnail.png has an invalid IEND chunk or trailing data")
            saw_end = True
            offset = chunk_end
            break

        offset = chunk_end
        chunk_index += 1

    if dimensions is None or not saw_image_data or not saw_end:
        raise PackageError("thumbnail.png is missing required IHDR, IDAT, or IEND chunks")
    if dimensions != (144, 144):
        raise PackageError(f"thumbnail.png must be 144x144, got {dimensions[0]}x{dimensions[1]}")
    return dimensions


def validate_payload(payload: dict[str, bytes]) -> tuple[str, str]:
    if set(payload) != set(ALLOWLIST):
        raise PackageError("payload does not match the literal allowlist")
    manifest = load_manifest(payload["info.json"])
    name = str(manifest["name"])
    version = str(manifest["version"])
    if newest_changelog_version(payload["changelog.txt"]) != version:
        raise PackageError("newest changelog version does not match info.json")
    png_dimensions(payload["thumbnail.png"])
    return name, version


def read_sources(root: Path) -> dict[str, bytes]:
    payload: dict[str, bytes] = {}
    for relative in ALLOWLIST:
        source = root
        for part in PurePosixPath(relative).parts:
            source = source / part
            try:
                source_stat = source.lstat()
            except FileNotFoundError as error:
                raise PackageError(f"missing allowlisted source: {relative}") from error
            if stat.S_ISLNK(source_stat.st_mode):
                raise PackageError(f"source path must not contain a symlink: {relative}")
        if stat.S_ISLNK(source_stat.st_mode) or not stat.S_ISREG(source_stat.st_mode):
            raise PackageError(f"source must be a regular non-symlink file: {relative}")
        payload[relative] = source.read_bytes()
    return payload


def expected_members(root_name: str) -> list[str]:
    return [f"{root_name}/{relative}" for relative in ALLOWLIST]


def build_zip_bytes(payload: dict[str, bytes], name: str, version: str) -> bytes:
    root_name = f"{name}_{version}"
    output = io.BytesIO()
    with zipfile.ZipFile(
        output,
        "w",
        compression=zipfile.ZIP_STORED,
        strict_timestamps=True,
    ) as archive:
        for relative in ALLOWLIST:
            info = zipfile.ZipInfo(f"{root_name}/{relative}", FIXED_TIME)
            info.compress_type = zipfile.ZIP_STORED
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | 0o644) << 16
            info.flag_bits = 0
            archive.writestr(info, payload[relative], compress_type=zipfile.ZIP_STORED)
    return output.getvalue()


def validate_container_bytes(data: bytes) -> None:
    if not data.startswith(b"PK\x03\x04"):
        raise PackageError("ZIP has prepended data or no local file header")
    eocd = data.rfind(b"PK\x05\x06")
    if eocd < 0 or eocd + 22 > len(data):
        raise PackageError("ZIP end-of-central-directory record is missing or truncated")
    comment_length = struct.unpack_from("<H", data, eocd + 20)[0]
    if comment_length != 0 or eocd + 22 != len(data):
        raise PackageError("ZIP has an archive comment or trailing data")


def validate_zip_bytes(
    data: bytes,
    payload: dict[str, bytes],
    name: str,
    version: str,
) -> None:
    validate_container_bytes(data)
    root_name = f"{name}_{version}"
    expected = expected_members(root_name)

    try:
        with zipfile.ZipFile(io.BytesIO(data), "r") as archive:
            infos = archive.infolist()
            names = [info.filename for info in infos]
            if len(names) != len(set(names)):
                raise PackageError("ZIP contains duplicate member names")
            if names != expected:
                raise PackageError(f"ZIP members or order differ from policy: {names}")
            if archive.comment:
                raise PackageError("ZIP archive comment is not allowed")

            roots: set[str] = set()
            packaged: dict[str, bytes] = {}
            for info in infos:
                if "\\" in info.filename:
                    raise PackageError(f"ZIP member contains a backslash: {info.filename}")
                path = PurePosixPath(info.filename)
                if path.is_absolute() or not path.parts or any(part in ("", ".", "..") for part in path.parts):
                    raise PackageError(f"unsafe ZIP member path: {info.filename}")
                roots.add(path.parts[0])
                if len(path.parts) < 2 or path.parts[0] != root_name:
                    raise PackageError(f"ZIP member has an unexpected root: {info.filename}")
                if info.is_dir():
                    raise PackageError(f"directory entries are not allowed: {info.filename}")
                mode = info.external_attr >> 16
                if stat.S_ISLNK(mode):
                    raise PackageError(f"symlink member is not allowed: {info.filename}")
                if info.flag_bits & 0x1:
                    raise PackageError(f"encrypted member is not allowed: {info.filename}")
                if info.comment or info.extra:
                    raise PackageError(f"member comments and extra fields are not allowed: {info.filename}")
                relative = "/".join(path.parts[1:])
                packaged[relative] = archive.read(info)

            if roots != {root_name}:
                raise PackageError(f"ZIP must contain one expected root, got {sorted(roots)}")
            bad_member = archive.testzip()
            if bad_member is not None:
                raise PackageError(f"ZIP CRC failed for {bad_member}")
    except (OSError, zipfile.BadZipFile, RuntimeError) as error:
        raise PackageError(f"invalid ZIP: {error}") from error

    if packaged != payload:
        raise PackageError("packaged file bytes differ from allowlisted sources")
    packaged_name, packaged_version = validate_payload(packaged)
    if (packaged_name, packaged_version) != (name, version):
        raise PackageError("packaged manifest differs from the expected name or version")


def checksum_bytes(zip_name: str, zip_bytes: bytes) -> tuple[str, bytes]:
    digest = hashlib.sha256(zip_bytes).hexdigest()
    return digest, f"{digest}  {zip_name}\n".encode("ascii")


def write_atomic(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and (path.is_symlink() or not path.is_file()):
        raise PackageError(f"refusing to replace non-regular output: {path}")
    temporary_path = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, prefix=f".{path.name}.", delete=False) as temporary:
            temporary_path = Path(temporary.name)
            temporary.write(data)
            temporary.flush()
            os.fchmod(temporary.fileno(), 0o644)
            os.fsync(temporary.fileno())
        os.replace(temporary_path, path)
    finally:
        if temporary_path is not None and temporary_path.exists():
            temporary_path.unlink()


def run(check: bool) -> int:
    root = Path(__file__).resolve().parent.parent
    payload = read_sources(root)
    name, version = validate_payload(payload)
    zip_name = f"{name}_{version}.zip"
    zip_bytes = build_zip_bytes(payload, name, version)
    validate_zip_bytes(zip_bytes, payload, name, version)
    digest, checksum = checksum_bytes(zip_name, zip_bytes)
    zip_path = root / "dist" / zip_name
    checksum_path = zip_path.with_suffix(".zip.sha256")

    if check:
        try:
            existing_zip = zip_path.read_bytes()
            existing_checksum = checksum_path.read_bytes()
        except FileNotFoundError as error:
            raise PackageError(f"missing package output for --check: {error.filename}") from error
        validate_zip_bytes(existing_zip, payload, name, version)
        if existing_zip != zip_bytes:
            raise PackageError(f"{zip_path} is not the deterministic archive expected from current sources")
        if existing_checksum != checksum:
            raise PackageError(f"{checksum_path} does not contain the expected SHA-256 record")
        action = "verified"
    else:
        write_atomic(zip_path, zip_bytes)
        write_atomic(checksum_path, checksum)
        action = "built"

    print(f"{action}: {zip_path}")
    print(f"sha256: {digest}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--check",
        action="store_true",
        help="verify existing package and checksum against deterministic expected bytes",
    )
    arguments = parser.parse_args()
    try:
        return run(arguments.check)
    except (OSError, PackageError) as error:
        print(f"package error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
