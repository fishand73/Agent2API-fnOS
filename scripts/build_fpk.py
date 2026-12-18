#!/usr/bin/env python3
"""Build and verify the Agent2API fnOS .fpk package.

Supports two build engines:
  1. Official `fnpack` CLI (auto-detected via FNPACK_BIN or PATH, or forced via --use-fnpack)
  2. Built-in pure-Python FPK packer (exact fnOS tar.gz + app.tgz + manifest MD5 checksum layout)
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FPK_SRC = ROOT / "fpk"
DIST_DIR = ROOT / "dist"

TEXT_EXTENSIONS = {".yaml", ".yml", ".conf", ".js", ".sh", ".json", ".env", ".txt", ".md"}
TEXT_FILENAMES = {
    "manifest",
    "config",
    "privilege",
    "resource",
    "install",
    "main",
    "install_init",
    "install_callback",
    "config_init",
    "config_callback",
    "upgrade_init",
    "upgrade_callback",
    "uninstall_init",
    "uninstall_callback",
}


def is_text_file(path: Path) -> bool:
    return path.suffix.lower() in TEXT_EXTENSIONS or path.name in TEXT_FILENAMES


def is_executable(rel_posix: str) -> bool:
    return rel_posix.startswith("cmd/") or rel_posix.endswith(".sh")


def read_normalized_bytes(path: Path) -> bytes:
    data = path.read_bytes()
    if is_text_file(path):
        data = data.replace(b"\r\n", b"\n").replace(b"\r", b"\n")
    return data


def read_png_size(path: Path) -> tuple[int, int]:
    raw = path.read_bytes()
    if raw[:8] != b"\x89PNG\r\n\x1a\n" or raw[12:16] != b"IHDR":
        raise ValueError(f"{path} is not a valid PNG file")
    return struct.unpack(">II", raw[16:24])


def parse_manifest(text: str) -> dict[str, str]:
    result: dict[str, str] = {}
    for idx, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if "=" not in line:
            raise ValueError(f"manifest line {idx} is not key=value: {line!r}")
        k, v = line.split("=", 1)
        result[k.strip()] = v.strip()
    return result


def validate_source(src: Path) -> dict[str, str]:
    required_files = [
        "manifest",
        "ICON.PNG",
        "ICON_256.PNG",
        "config/privilege",
        "config/resource",
        "cmd/main",
        "app/ui/config",
        "app/ui/images/icon_64.png",
        "app/ui/images/icon_256.png",
        "app/docker/docker-compose.yaml",
        "app/docker/nginx.conf",
        "app/docker/fnos-shim.js",
        "app/docker/gateway-entrypoint.sh",
    ]
    for rel in required_files:
        p = src / rel
        if not p.is_file():
            raise FileNotFoundError(f"Missing required FPK file: {p}")

    # 1. Validate manifest
    manifest_text = read_normalized_bytes(src / "manifest").decode("utf-8")
    manifest = parse_manifest(manifest_text)
    for key in (
        "appname",
        "version",
        "display_name",
        "platform",
        "source",
        "desktop_uidir",
        "desktop_applaunchname",
    ):
        if not manifest.get(key):
            raise ValueError(f"manifest missing required key: {key}")

    # 2. Validate JSON files
    json_files = [
        "config/privilege",
        "config/resource",
        "app/ui/config",
        "wizard/install",
        "wizard/config",
    ]
    parsed_json: dict[str, object] = {}
    for rel in json_files:
        p = src / rel
        if p.is_file():
            parsed_json[rel] = json.loads(read_normalized_bytes(p).decode("utf-8"))

    # 3. Validate Unified Gateway consistency across ui/config, manifest, and nginx.conf
    ui_cfg = parsed_json["app/ui/config"]
    assert isinstance(ui_cfg, dict) and ".url" in ui_cfg
    launch_name = manifest["desktop_applaunchname"]
    if launch_name not in ui_cfg[".url"]:
        raise ValueError(f"desktop_applaunchname {launch_name!r} not found in app/ui/config")
    entry = ui_cfg[".url"][launch_name]
    gw_prefix = entry.get("gatewayPrefix", "")
    gw_socket = entry.get("gatewaySocket", "")
    if not gw_prefix.startswith("/app/"):
        raise ValueError(f"Invalid gatewayPrefix in app/ui/config: {gw_prefix!r}")
    if not gw_socket.endswith(".sock"):
        raise ValueError(f"Invalid gatewaySocket in app/ui/config: {gw_socket!r}")

    nginx_conf = read_normalized_bytes(src / "app/docker/nginx.conf").decode("utf-8")
    if gw_socket not in nginx_conf:
        raise ValueError(f"nginx.conf does not reference gatewaySocket {gw_socket!r}")
    if gw_prefix not in nginx_conf:
        raise ValueError(f"nginx.conf does not reference gatewayPrefix {gw_prefix!r}")

    # 4. Validate PNG icon dimensions
    expected_icons = {
        "ICON.PNG": (64, 64),
        "ICON_256.PNG": (256, 256),
        "app/ui/images/icon_64.png": (64, 64),
        "app/ui/images/icon_256.png": (256, 256),
    }
    for rel, dims in expected_icons.items():
        actual = read_png_size(src / rel)
        if actual != dims:
            raise ValueError(f"{rel} expected {dims}, got {actual}")

    return manifest


def add_dir_to_tar(tar: tarfile.TarFile, arcname: str, mode: int = 0o755) -> None:
    info = tarfile.TarInfo(name=arcname.rstrip("/") + "/")
    info.type = tarfile.DIRTYPE
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    info.mtime = 1700000000
    tar.addfile(info)


def ensure_parent_dirs(tar: tarfile.TarFile, arcname: str, emitted: set[str]) -> None:
    parts = arcname.split("/")
    for i in range(1, len(parts)):
        d = "/".join(parts[:i])
        if d not in emitted:
            emitted.add(d)
            add_dir_to_tar(tar, d)


def add_bytes_to_tar(tar: tarfile.TarFile, arcname: str, data: bytes, mode: int, emitted: set[str] | None = None) -> None:
    if emitted is not None:
        ensure_parent_dirs(tar, arcname, emitted)
    info = tarfile.TarInfo(name=arcname)
    info.size = len(data)
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    info.mtime = 1700000000
    tar.addfile(info, io.BytesIO(data))


def build_with_python(src: Path, out_fpk: Path) -> None:
    # 1. Build app.tgz from src/app/*
    app_dir = src / "app"
    app_buf = io.BytesIO()
    with tarfile.open(fileobj=app_buf, mode="w:gz", format=tarfile.USTAR_FORMAT) as app_tar:
        emitted_app: set[str] = set()
        for path in sorted(app_dir.rglob("*")):
            if path.is_dir():
                continue
            rel = path.relative_to(app_dir).as_posix()
            data = read_normalized_bytes(path)
            mode = 0o755 if is_executable(rel) else 0o644
            add_bytes_to_tar(app_tar, rel, data, mode, emitted_app)
    app_tgz_bytes = app_buf.getvalue()
    checksum = hashlib.md5(app_tgz_bytes).hexdigest()

    # 2. Inject checksum into manifest (without mutating source manifest)
    manifest_lines = read_normalized_bytes(src / "manifest").decode("utf-8").splitlines()
    found_checksum = False
    updated_lines: list[str] = []
    for line in manifest_lines:
        if line.strip().startswith("checksum="):
            updated_lines.append(f"checksum={checksum}")
            found_checksum = True
        else:
            updated_lines.append(line)
    if not found_checksum:
        updated_lines.append(f"checksum={checksum}")
    manifest_bytes = ("\n".join(updated_lines) + "\n").encode("utf-8")

    # 3. Assemble outer .fpk (tar.gz)
    out_fpk.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(out_fpk, mode="w:gz", format=tarfile.USTAR_FORMAT) as fpk_tar:
        emitted_outer: set[str] = set()
        add_bytes_to_tar(fpk_tar, "manifest", manifest_bytes, 0o644)
        add_bytes_to_tar(fpk_tar, "app.tgz", app_tgz_bytes, 0o644)

        for top_name in ("ICON.PNG", "ICON_256.PNG"):
            p = src / top_name
            add_bytes_to_tar(fpk_tar, top_name, p.read_bytes(), 0o644)

        for folder in ("cmd", "config", "wizard"):
            dir_path = src / folder
            if not dir_path.is_dir():
                continue
            for path in sorted(dir_path.rglob("*")):
                if path.is_dir():
                    continue
                rel = path.relative_to(src).as_posix()
                data = read_normalized_bytes(path)
                mode = 0o755 if is_executable(rel) else 0o644
                add_bytes_to_tar(fpk_tar, rel, data, mode, emitted_outer)


def find_fnpack() -> str | None:
    env_bin = os.environ.get("FNPACK_BIN")
    if env_bin and Path(env_bin).is_file():
        return env_bin
    for name in ("fnpack", "fnpack.exe"):
        found = shutil.which(name)
        if found:
            return found
    return None


def build_with_fnpack(fnpack_bin: str, src: Path, out_fpk: Path, nosign: bool) -> None:
    out_fpk.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="agent2api-fnpack-") as tmp:
        stage = Path(tmp) / "pkg"
        for path in src.rglob("*"):
            rel = path.relative_to(src)
            dst = stage / rel
            if path.is_dir():
                dst.mkdir(parents=True, exist_ok=True)
            else:
                dst.parent.mkdir(parents=True, exist_ok=True)
                dst.write_bytes(read_normalized_bytes(path))
                if os.name != "nt" and is_executable(rel.as_posix()):
                    os.chmod(dst, 0o755)

        cmd = [fnpack_bin, "build", "--directory", str(stage)]
        if nosign:
            cmd.append("--nosign")
        subprocess.run(cmd, cwd=stage, check=True)

        built_files = list(stage.glob("*.fpk"))
        if not built_files:
            raise RuntimeError("fnpack build succeeded but no .fpk file was produced")
        shutil.copy2(built_files[0], out_fpk)


def verify_fpk(fpk_path: Path) -> None:
    with tarfile.open(fpk_path, mode="r:gz") as outer:
        members = {m.name.lstrip("./"): m for m in outer.getmembers()}
        for required in ("manifest", "app.tgz", "ICON.PNG", "ICON_256.PNG", "cmd/main", "config/resource", "config/privilege"):
            if required not in members:
                raise AssertionError(f"Archive missing required entry: {required}")

        manifest_raw = outer.extractfile(members["manifest"]).read()
        if b"\r" in manifest_raw:
            raise AssertionError("manifest contains CR line endings")
        manifest = parse_manifest(manifest_raw.decode("utf-8"))

        app_tgz_raw = outer.extractfile(members["app.tgz"]).read()
        actual_md5 = hashlib.md5(app_tgz_raw).hexdigest()
        if manifest.get("checksum") != actual_md5:
            raise AssertionError(f"checksum mismatch: manifest={manifest.get('checksum')} actual={actual_md5}")

        # Verify cmd/* permissions and LF endings
        for name, m in members.items():
            if name.startswith("cmd/") and m.isfile():
                if (m.mode & 0o111) == 0:
                    raise AssertionError(f"{name} is not executable (mode={oct(m.mode)})")
                content = outer.extractfile(m).read()
                if b"\r" in content:
                    raise AssertionError(f"{name} contains CR line endings")

        # Verify inner app.tgz
        with tarfile.open(fileobj=io.BytesIO(app_tgz_raw), mode="r:gz") as inner:
            inner_members = {m.name.lstrip("./"): m for m in inner.getmembers()}
            for req in (
                "ui/config",
                "ui/images/icon_64.png",
                "ui/images/icon_256.png",
                "docker/docker-compose.yaml",
                "docker/nginx.conf",
                "docker/fnos-shim.js",
                "docker/gateway-entrypoint.sh",
            ):
                if req not in inner_members:
                    raise AssertionError(f"app.tgz missing required entry: {req}")

            sh_member = inner_members["docker/gateway-entrypoint.sh"]
            if (sh_member.mode & 0o111) == 0:
                raise AssertionError("docker/gateway-entrypoint.sh is not executable")
            if b"\r" in inner.extractfile(sh_member).read():
                raise AssertionError("docker/gateway-entrypoint.sh contains CR line endings")

    print(f"Verified {fpk_path.name} successfully (MD5={actual_md5}, {fpk_path.stat().st_size} bytes)")


def main() -> None:
    parser = argparse.ArgumentParser(description="Build Agent2API fnOS .fpk package")
    parser.add_argument("--use-fnpack", action="store_true", help="Require official fnpack binary")
    parser.add_argument("--python-only", action="store_true", help="Force built-in Python packer")
    parser.add_argument("--nosign", action="store_true", help="Pass --nosign when using fnpack")
    parser.add_argument("--output", type=Path, default=None, help="Output .fpk path")
    args = parser.parse_args()

    manifest = validate_source(FPK_SRC)
    appname = manifest["appname"]
    version = manifest["version"]
    out_fpk = args.output or (DIST_DIR / f"{appname}-{version}.fpk")

    fnpack_bin = None if args.python_only else find_fnpack()
    if args.use_fnpack and not fnpack_bin:
        print("Error: --use-fnpack requested, but fnpack binary was not found in PATH or FNPACK_BIN.", file=sys.stderr)
        sys.exit(1)

    if fnpack_bin:
        print(f"Building with official fnpack: {fnpack_bin}")
        build_with_fnpack(fnpack_bin, FPK_SRC, out_fpk, nosign=args.nosign)
    else:
        print("Building with built-in Python FPK packager...")
        build_with_python(FPK_SRC, out_fpk)

    verify_fpk(out_fpk)


if __name__ == "__main__":
    main()
