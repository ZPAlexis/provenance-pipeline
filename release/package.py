"""Packages the release (Stage 5a): the Claude Desktop extension, and a zip for Windows and one for Mac.

    python3 release/package.py --version 1.0.0 --image ghcr.io/zpalexis/provenance-pipeline:1 --out dist

Each zip holds one folder, "Provenance Pipeline": its four launchers and their support script, the extension,
compose.yaml with the .env naming the image it runs, api-key.txt and a read-me. Line endings and modes are set
here, whatever the checkout's: the Windows files CRLF, the rest LF, the Mac launchers executable. So a zip made on
any machine opens right on both, and the same files make the same zip.
"""

import argparse
import io
import json
import pathlib
import re
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
REPOSITORY = "https://github.com/ZPAlexis/provenance-pipeline"
FOLDER = "Provenance Pipeline"
EXTENSION = "Provenance Pipeline.mcpb"
STAMP = (2026, 1, 1, 0, 0, 0)  # every entry's time, so the same files make the same zip
SEMVER = re.compile(r"\A\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?\Z")


def text(path, crlf=False, guide=None):
    body = path.read_text(encoding="utf-8").replace("\r\n", "\n")
    if guide:
        body = body.replace("{guide}", guide)
    return (body.replace("\n", "\r\n") if crlf else body).encode("utf-8")


def guide(version):
    """The install guide as this version has it: at its tag, or on main for a build that has none."""
    ref = "main" if re.search(r"-(dev|check)", version) else f"v{version}"
    return f"{REPOSITORY}/blob/{ref}/docs/install.md"


def add(archive, name, data, executable=False):
    info = zipfile.ZipInfo(name, date_time=STAMP)
    info.create_system = 3  # Unix, so its mode is read: macOS's Archive Utility keeps the executable bit
    info.external_attr = (0o100755 if executable else 0o100644) << 16
    info.compress_type = zipfile.ZIP_DEFLATED
    archive.writestr(info, data)


def extension(version):
    """The extension Claude Desktop installs: its manifest at this version, the script that reaches the container."""
    manifest = json.loads((HERE / "extension/manifest.json").read_text(encoding="utf-8"))
    manifest["version"] = version
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        add(archive, "manifest.json", (json.dumps(manifest, indent=2) + "\n").encode("utf-8"))
        add(archive, "server/index.js", text(HERE / "extension/server/index.js"))
        add(archive, "icon.png", (ROOT / "public/icon.png").read_bytes())
    return out.getvalue()


def release(path, windows, version, image, mcpb):
    launchers = HERE / ("windows" if windows else "mac")
    support = "launcher.ps1" if windows else "launcher.sh"
    with zipfile.ZipFile(path, "w") as archive:
        for launcher in sorted(launchers.glob("*.bat" if windows else "*.command")):
            add(archive, f"{FOLDER}/{launcher.name}", text(launcher, crlf=windows), executable=not windows)
        add(archive, f"{FOLDER}/support/{support}", text(launchers / "support" / support, crlf=windows),
            executable=not windows)
        add(archive, f"{FOLDER}/compose.yaml", text(HERE / "compose.yaml"))
        add(archive, f"{FOLDER}/.env", f"PROVENANCE_PIPELINE_IMAGE={image}\n".encode("utf-8"))
        add(archive, f"{FOLDER}/api-key.txt", text(HERE / "common/api-key.txt", crlf=windows))
        add(archive, f"{FOLDER}/Read me.txt", text(HERE / "common/Read me.txt", crlf=windows, guide=guide(version)))
        add(archive, f"{FOLDER}/{EXTENSION}", mcpb)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", required=True, help="the release's version, as 1.2.3 or 1.2.3-rc.1")
    parser.add_argument("--image", required=True, help="the image the release runs, e.g. ghcr.io/owner/name:1")
    parser.add_argument("--out", default="dist", help="the folder the files go to")
    args = parser.parse_args()
    if not SEMVER.match(args.version):
        parser.error(f"--version {args.version!r} isn't a version such as 1.2.3 or 1.2.3-rc.1")

    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    mcpb = extension(args.version)
    for system, windows in (("Windows", True), ("Mac", False)):
        path = out / f"Provenance-Pipeline-{args.version}-{system}.zip"
        release(path, windows, args.version, args.image, mcpb)
        print(path)
    # On its own too, named without spaces: a release's download names turn them into dots.
    standalone = out / f"Provenance-Pipeline-{args.version}.mcpb"
    standalone.write_bytes(mcpb)
    print(standalone)


if __name__ == "__main__":
    main()
