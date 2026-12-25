#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Packs a finished Linux build into a .deb. Runs on Debian or Ubuntu.

Usage: build_deb.py <bundle folder> <output folder> [--version 0.1.0]
The same input gives the same file: owners, times and order are fixed.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
# Opened while the app runs, so dpkg-shlibdeps cannot see them. test_deb.sh notices a missing one.
# The GStreamer packages play sound and video; parecord and pactl of pulseaudio-utils record.
RUNTIME_PACKAGES = ["gstreamer1.0-libav", "gstreamer1.0-plugins-base", "gstreamer1.0-plugins-good",
                    "libegl1", "libgl1", "libgles2", "pulseaudio-utils"]
sys.path.insert(0, str(ROOT / "tool"))
from generate_brand import load  # noqa: E402


def run(*command, **options):
    return subprocess.run(command, check=True, text=True, capture_output=True, **options).stdout.strip()


def app_version():
    return re.search(r"^version: ([^+\s]+)", (ROOT / "app/pubspec.yaml").read_text(), re.M)[1]


def debian_version(version):
    if not re.fullmatch(r"\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?", version):
        sys.exit(f"{version} is not a version such as 0.1.0 or 0.1.0-beta.1")
    return version.replace("-", "~", 1)  # "~" sorts a beta before its release


def write(path, text, mode=0o644):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")
    path.chmod(mode)


def dependencies(tree, program):
    """Asks Debian's own tool which packages the program and its libraries need."""
    with tempfile.TemporaryDirectory() as work:
        write(Path(work) / "debian/control", "Source: app\n\nPackage: app\nArchitecture: any\n")
        libraries = [str(p) for p in sorted((program / "lib").glob("*.so"))]
        out = run("dpkg-shlibdeps", "-O", f"-l{program / 'lib'}", "--ignore-missing-info",
                  str(program / "app"), *libraries, cwd=work)
    found = out.removeprefix("shlibs:Depends=").split(", ")
    return ", ".join(sorted({*found, *RUNTIME_PACKAGES}))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--version", default=app_version())
    args = parser.parse_args()
    brand, ids = load("brand.yaml"), load("ids.yaml")
    package, app_id = brand["package"], ids["app_id"]
    version, architecture = debian_version(args.version), run("dpkg", "--print-architecture")
    epoch = os.environ.get("SOURCE_DATE_EPOCH") or run("git", "log", "-1", "--format=%ct", cwd=ROOT)

    with tempfile.TemporaryDirectory() as work:
        tree = Path(work) / "tree"
        # The folder has a neutral name, so a new product name moves nothing.
        program = tree / "usr/lib" / app_id
        shutil.copytree(args.bundle, program)
        for path in program.rglob("*"):
            path.chmod(0o755 if path.is_dir() or path == program / "app" else 0o644)
        (tree / "usr/bin").mkdir(parents=True)
        (tree / "usr/bin" / package).symlink_to(f"../lib/{app_id}/app")

        write(tree / f"usr/share/applications/{app_id}.desktop", "\n".join([
            "[Desktop Entry]", "Type=Application", f"Name={brand['short_name']}",
            f"X-GNOME-FullName={brand['name']}", "GenericName=Messenger", "GenericName[de]=Messenger",
            "Comment=Chats and email in one place", "Comment[de]=Chats und E-Mail an einem Ort",
            f"Exec={package}", f"Icon={app_id}", "Terminal=false",
            "Categories=Network;InstantMessaging;Email;", "Keywords=Matrix;Chat;Mail;",
            f"StartupWMClass={app_id}", "StartupNotify=true",
            # Lists the app in the notification settings of GNOME before its first notice.
            "X-GNOME-UsesNotifications=true", ""]))
        icons = ROOT / "app/linux/icons"
        hicolor = tree / "usr/share/icons/hicolor"
        for size in (48, 128, 256, 512):
            target = hicolor / f"{size}x{size}/apps/{app_id}.png"
            target.parent.mkdir(parents=True)
            shutil.copyfile(icons / f"app-{size}.png", target)
        (hicolor / "scalable/apps").mkdir(parents=True)
        shutil.copyfile(icons / "app.svg", hicolor / f"scalable/apps/{app_id}.svg")

        docs = tree / "usr/share/doc" / package
        write(docs / "copyright", "\n".join([
            "Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/",
            f"Upstream-Name: {brand['name']}", f"Source: {brand['repository']}", "",
            "Files: *", f"Copyright: {brand['publisher']}", "License: AGPL-3.0-or-later",
            " This program is free software under the GNU Affero General Public License,",
            " version 3 or any later version. The full text is in LICENSE.gz beside this file.",
            " .", " Licences of the included libraries: see NOTICES.Z in the program folder.", ""]))
        shutil.copyfile(ROOT / "LICENSE", docs / "LICENSE")
        run("gzip", "-9n", str(docs / "LICENSE"))
        write(docs / "changelog", f"{package} ({version}) stable; urgency=medium\n\n"
              f"  * See {brand['repository']}/releases\n\n -- {brand['publisher']} <noreply@users.noreply.github.com>  "
              + run("date", "-uRd", f"@{epoch}") + "\n")
        run("gzip", "-9n", str(docs / "changelog"))

        size = sum(p.stat().st_size for p in tree.rglob("*") if p.is_file() and not p.is_symlink()) // 1024 + 1
        write(tree / "DEBIAN/control", "\n".join([
            f"Package: {package}", f"Version: {version}", f"Architecture: {architecture}",
            f"Maintainer: {brand['publisher']} <noreply@users.noreply.github.com>",
            f"Installed-Size: {size}", f"Depends: {dependencies(tree, program)}",
            "Section: net", "Priority: optional", f"Homepage: {brand['website']}",
            f"Description: {brand['description'].rstrip('.')}",
            " Reads and writes Matrix chats, including chats from other services that",
            " arrive through bridges on your own server, and email. Everything stored on",
            " this computer is encrypted.", ""]))
        for path in tree.rglob("*"):
            if path.is_dir():
                path.chmod(0o755)
        args.output.mkdir(parents=True, exist_ok=True)
        target = args.output.resolve() / f"{package}_{version}_{architecture}.deb"
        run("dpkg-deb", "--root-owner-group", "-Zxz", "--build", str(tree), str(target),
            env={**os.environ, "SOURCE_DATE_EPOCH": epoch})
    print(target)


if __name__ == "__main__":
    main()
