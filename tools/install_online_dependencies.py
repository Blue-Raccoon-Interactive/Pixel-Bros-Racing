"""Install the pinned Pixel Bros Racing online add-ons for Windows and Linux."""

import argparse
import hashlib
from io import BytesIO
from pathlib import Path, PurePosixPath
from urllib.request import urlopen
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent.parent
PACKAGES = {
    "webrtc": (
        "https://github.com/godotengine/webrtc-native/releases/download/"
        "1.2.2-stable/godot-extension-webrtc_native.zip",
        "98e9446921740d995bd9ca1be48798dc3c2ceed51e044a25ce18b3cff11f56e5",
        "addons/webrtc_native",
    ),
    "tube": (
        "https://codeload.github.com/godot-tube/tube/zip/2dfc5c1ef8432af121eee775b5cd4ca2edc93bca",
        "85e1cbafda1ea724d4ed3e4792c41c0eb9fe6d2f1c051cf747fd410b59ede535",
        "tube-2dfc5c1ef8432af121eee775b5cd4ca2edc93bca/addons/tube",
    ),
}


def install(name, archives):
    url, expected, prefix = PACKAGES[name]
    if archives:
        payload = (archives / f"{name}.zip").read_bytes()
    else:
        with urlopen(url, timeout=60) as response:
            payload = response.read()
    if hashlib.sha256(payload).hexdigest() != expected:
        raise ValueError(f"SHA-256 divergente para {name}")
    dest = ROOT / "addons" / PurePosixPath(prefix).name
    copies = []
    with ZipFile(BytesIO(payload)) as archive:
        for entry in archive.infolist():
            if entry.is_dir() or not entry.filename.startswith(prefix + "/"):
                continue
            relative = PurePosixPath(entry.filename.removeprefix(prefix + "/"))
            if ".." in relative.parts or relative.is_absolute():
                raise ValueError(f"Caminho inesperado em {name}: {relative}")
            if name == "webrtc" and relative.parts[0] == "lib" and not any(
                f".{platform}." in relative.name for platform in ("windows", "linux")
            ):
                continue
            path = dest.joinpath(*relative.parts)
            contents = archive.read(entry)
            if path.exists():
                if path.read_bytes() != contents:
                    raise FileExistsError(f"Arquivo local diferente: {path}")
                copies.append((path, None))
            else:
                copies.append((path, contents))
    if not copies:
        raise ValueError(f"Nenhum arquivo encontrado para {name}")
    for path, contents in copies:
        if contents is not None:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(contents)
    print(f"{name} -> {dest} ({len(copies)} arquivos verificados)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive-dir", type=Path, help="Lê webrtc.zip e tube.zip locais")
    args = parser.parse_args()
    for package in PACKAGES:
        install(package, args.archive_dir)
    template = ROOT / "tools/online_tube/tracker_client.gd.in"
    dest = ROOT / "addons/tube/pbr_tracker_client.gd"
    dest.write_bytes(template.read_bytes())


if __name__ == "__main__":
    main()
