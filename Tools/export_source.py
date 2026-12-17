"""Create a source-only archive without Git metadata, xattrs or local timestamps."""

import hashlib
from pathlib import Path
import zipfile

ROOT = Path(__file__).resolve().parent.parent
# Keep this explicit. Never include build products or the contents of releases/.
FILES = """
.editorconfig
.gitattributes
.github/ISSUE_TEMPLATE/bug_report.md
.github/PULL_REQUEST_TEMPLATE.md
.github/workflows/checks.yml
.gitignore
AGENTS.md
CHANGELOG.md
CONTRIBUTING.md
Docs/guard-flow.svg
Docs/guard.md
LICENSE
README.md
SECURITY.md
THIRD_PARTY_NOTICES.md
Sources/AdvancedTab.swift
Sources/AppDelegate.swift
Sources/Engine.swift
Sources/EngineStatus.swift
Sources/GeneralTab.swift
Sources/IdleMonitor.swift
Sources/MainViewController.swift
Sources/PanelController.swift
Sources/Settings.swift
Sources/Theme.swift
Sources/TouchBar.swift
Sources/TouchBarPin-Bridging.h
Sources/WakeEvents.swift
Sources/main.swift
Tests/Engine/main.swift
Tests/Window/main.swift
Tests/main.swift
Tools/export_source.py
Tools/Update.swift
Tools/icon_1024.png
Tools/makeicon.swift
Tools/probe.swift
Tools/windowshot.swift
build.sh
test.sh
""".split()


def export():
    out = ROOT / "releases"
    if out.is_symlink():
        raise SystemExit("Expected a local releases directory")
    out.mkdir(exist_ok=True)
    target = out / "TouchBarPin-source.zip"
    checksum = target.with_suffix(".zip.sha256")
    if target.is_symlink() or checksum.is_symlink():
        raise SystemExit("Refusing to overwrite a symlink")
    entries = []
    for name in FILES:
        path = ROOT / name
        if not path.is_file() or path.resolve() != path or ROOT not in path.resolve().parents:
            raise SystemExit(f"Missing or unsafe source file: {name}")
        data = path.read_bytes()
        if name.endswith(".png") and any(k in data for k in (b"eXIf", b"tEXt", b"iTXt", b"zTXt")):
            raise SystemExit(f"Review image metadata before export: {name}")
        if not name.endswith(".png"):
            data.decode("utf-8")
        entries.append((name, data))
    with zipfile.ZipFile(target, "w") as archive:
        for name, data in entries:
            item = zipfile.ZipInfo("TouchBarPin/" + name)
            item.create_system = 3
            item.external_attr = (0o100755 if name.endswith(".sh") else 0o100644) << 16
            archive.writestr(item, data, compress_type=zipfile.ZIP_DEFLATED)
    digest = hashlib.sha256(target.read_bytes()).hexdigest()
    checksum.write_text(f"{digest}  {target.name}\n", encoding="ascii")
    print(f"{target.name}: {len(entries)} files, SHA-256 {digest}")


if __name__ == "__main__":
    export()
