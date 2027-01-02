"""Exporta o Pixel Bros Racing Windows x64 com os addons online instalados."""

import argparse
import json
import re
from pathlib import Path
import shutil
import subprocess
import tempfile
from urllib.parse import urlsplit
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parents[1]
EXE = "Pixel Bros Racing.exe"
DLL = "libwebrtc_native.windows.template_release.x86_64.dll"
RESOURCES = ("assets", "data", "scenes", "scripts", "sound")
ROOT_FILES = ("barsHorizontal.png", "barsHorizontal.png.import", "default_bus_layout.tres",
              "icon.svg", "icon.svg.import")


def run_godot(executable, project, log, *args):
    result = subprocess.run(
        [str(executable), "--headless", "--path", str(project), "--log-file", str(log), *args],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace",
        check=False,
    )
    log.write_text(result.stdout, encoding="utf-8")
    if result.returncode or "SCRIPT ERROR:" in result.stdout or "Failed loading resource:" in result.stdout:
        raise RuntimeError(f"Godot falhou. Consulte {log}")


def prepare_project(stage, args):
    for directory in RESOURCES:
        shutil.copytree(ROOT / directory, stage / directory,
                        ignore=shutil.ignore_patterns(".godot", "__pycache__", ".DS_Store", "tests"))
    for filename in ROOT_FILES:
        shutil.copy2(ROOT / filename, stage)
    addons = ROOT / "addons"
    shutil.copytree(addons / "tube", stage / "addons" / "tube",
                    ignore=shutil.ignore_patterns(".godot", ".git", "inspector", "icons",
                                                  "plugin.cfg", "tube_addon.gd*", "tube_inspector.tscn"))
    native = stage / "addons" / "webrtc_native"
    shutil.copytree(addons / "webrtc_native", native, ignore=shutil.ignore_patterns("lib"))
    (native / "lib").mkdir()
    for suffix in ("debug", "release"):
        name = f"libwebrtc_native.windows.template_{suffix}.x86_64.dll"
        shutil.copy2(addons / "webrtc_native" / "lib" / name, native / "lib")

    project = (ROOT / "project.godot").read_text(encoding="utf-8")
    project = "\n".join(line for line in project.splitlines()
                        if not line.startswith(("_mcp_game_helper=", 'enabled=PackedStringArray("res://addons/godot_ai/')))
    project += (
        "\n\n[online]\n\n"
        f"development={str(args.development).lower()}\n"
        f"tracker_url={json.dumps(args.tracker)}\n"
        f"stun_urls={json.dumps(args.stun)}\n"
        f"turn_url={json.dumps(args.turn)}\n"
        f"turn_credentials_url={json.dumps(args.turn_credentials_url)}\n"
    )
    (stage / "project.godot").write_text(project, encoding="utf-8")
    presets = (ROOT / "export_presets.cfg").read_text(encoding="utf-8")
    windows = presets[presets.index("[preset.0]"):presets.index("[preset.1]")]
    windows = windows.replace("binary_format/embed_pck=true", "binary_format/embed_pck=false")
    windows = windows.replace("debug/export_console_wrapper=1", "debug/export_console_wrapper=0")
    (stage / "export_presets.cfg").write_text(windows, encoding="utf-8")


def package(args):
    work = Path(tempfile.mkdtemp(prefix="windows-export-", dir=ROOT / ".godot"))
    stage = work / "project"
    stage.mkdir()
    output = work / "package"
    output.mkdir()
    prepare_project(stage, args)

    run_godot(args.godot, stage, work / "import.log", "--editor", "--import")
    run_godot(args.godot, stage, work / "export.log", "--export-release", "Windows Desktop", str(output / EXE))
    if not (output / EXE).is_file() or not (output / Path(EXE).with_suffix(".pck")).is_file():
        raise RuntimeError(f"Exportação incompleta em {output}")
    libraries = list(output.rglob("*.dll"))
    if not any(path.name == DLL for path in libraries):
        raise RuntimeError(f"WebRTC Native x64 ausente em {output}")

    notices_script = work / "godot_notices.gd"
    notices_script.write_text(
        "extends SceneTree\n\nfunc _initialize() -> void:\n"
        "\tvar folder := OS.get_cmdline_user_args()[0]\n"
        "\tvar license := FileAccess.open(folder.path_join(\"Godot.txt\"), FileAccess.WRITE)\n"
        "\tlicense.store_string(Engine.get_license_text())\n"
        "\tvar copyright := FileAccess.open(folder.path_join(\"Godot-third-party.json\"), FileAccess.WRITE)\n"
        "\tcopyright.store_string(JSON.stringify({\"components\": Engine.get_copyright_info(), "
        "\"licenses\": Engine.get_license_info()}, \"  \"))\n\tquit()\n",
        encoding="utf-8",
    )
    notices = output / "Licencas"
    notices.mkdir()
    run_godot(args.godot, stage, work / "licenses.log", "--script", str(notices_script), "--", str(notices))
    shutil.copy2(ROOT / "addons" / "tube" / "LICENCE.md", notices / "Tube.md")
    for path in (ROOT / "addons" / "webrtc_native").glob("LICENSE.*"):
        shutil.copy2(path, notices)
    readme = (
        "Extraia todos os arquivos e abra Pixel Bros Racing.exe.\n"
        "Pacote experimental Windows x64. Godot não é necessário para jogar.\n"
    )
    if not args.tracker:
        readme += "Online indisponível neste pacote. Rede Local e single-player estão disponíveis.\n"
    elif args.development:
        readme += "Online configurado para ambiente de desenvolvimento.\n"
    (output / "Leia-me.txt").write_text(readme, encoding="utf-8")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(args.output, "x", compression=ZIP_DEFLATED) as archive:
        for path in sorted(output.rglob("*")):
            if path.is_file():
                archive.write(path, path.relative_to(output))
    print(f"Pacote: {args.output}\nExportação e logs: {work}")


def public_url(value, schemes, *, needs_path=False):
    if any(character.isspace() or ord(character) < 32 for character in value):
        return False
    try:
        url = urlsplit(value)
        return (
            url.scheme in schemes and url.hostname and url.username is None and url.password is None
            and not url.fragment and not url.query and (url.port is None or url.port > 0)
            and (not needs_path or url.path.startswith("/"))
        )
    except ValueError:
        return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--tracker", default="")
    parser.add_argument("--stun", default="", help="URLs STUN separadas por vírgula")
    parser.add_argument("--turn", default="", help="URL pública TURN")
    parser.add_argument("--turn-credentials-url", default="", help="URL HTTPS de emissão temporária")
    parser.add_argument("--development", action="store_true", help="identifica o ambiente de teste e permite ws://")
    args = parser.parse_args()
    args.godot = args.godot.resolve()
    args.output = args.output.resolve()
    if args.tracker:
        schemes = ("ws", "wss") if args.development else ("wss",)
        if not public_url(args.tracker, schemes):
            parser.error("Use um endereço WSS sem credenciais, parâmetros ou fragmentos. ws:// exige --development.")
    ice_host = r"(?:[A-Za-z0-9.-]+|\[[0-9a-fA-F:]+\])(?::[0-9]{1,5})?"
    if args.stun and any(not re.fullmatch("stun:" + ice_host, url) for url in args.stun.split(",")):
        parser.error("Use URLs stun: separadas por vírgula.")
    if args.turn and not re.fullmatch("turns?:" + ice_host + r"(?:\?transport=(?:tcp|udp))?", args.turn):
        parser.error("Use uma URL turn: ou turns: sem credenciais.")
    if bool(args.turn) != bool(args.turn_credentials_url) or (args.turn and not args.tracker):
        parser.error("Configure --tracker, --turn e --turn-credentials-url para usar TURN.")
    if args.turn_credentials_url and not public_url(args.turn_credentials_url, ("https",), needs_path=True):
        parser.error("Use o caminho HTTPS do emissor, sem credenciais, parâmetros ou fragmentos.")
    if not args.godot.is_file() or not (ROOT / "addons" / "tube" / "pbr_tracker_client.gd").is_file():
        parser.error("Informe o executável Godot e instale os addons com tools/install_online_dependencies.py.")
    if args.output.exists():
        parser.error("Escolha um novo nome para o ZIP de saída.")
    (ROOT / ".godot").mkdir(exist_ok=True)
    package(args)


if __name__ == "__main__":
    main()
