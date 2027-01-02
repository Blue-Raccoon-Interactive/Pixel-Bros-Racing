"""Exercita a etapa 5.3 em instâncias Godot/ENet reais, com entradas simuladas."""

import argparse
from configparser import ConfigParser
from math import dist
from os import environ
from pathlib import Path
from shutil import copyfile
from time import monotonic, sleep
from unittest.mock import patch

from run_full_lan_race_tests import checkpoint, create_match, lap_sequence
from run_lan_race_tests import drive, join, observe, speed
from run_lobby_tests import (
    MENU, RACING, add_transport_option, assert_offline, assert_racing, cluster, is_online,
    open_room, roster, wait_for,
)


def menu(race):
    return race["rules"]["menu"]


def read_menu(peer):
    return menu(peer.read()["race"])


def key(peer, code, pressed, echo=False):
    peer.send("race_menu_input", kind="key", code=code, pressed=pressed, echo=echo)


def pad(peer, code, pressed):
    peer.send("race_menu_input", kind="button", code=code, pressed=pressed)


def axis(peer, number, value):
    peer.send("race_menu_input", kind="axis", axis=number, value=value)


def button(peer, path, method="mouse", **kwargs):
    peer.send("race_menu_button", path=path, method=method, **kwargs)


def capture(peer, output, name):
    if output is None:
        return
    peer.send("capture_png", name=name)
    png = peer.directory / f"{name}.png"
    header = b"\x89PNG\r\n\x1a\n"
    wait_for(lambda: png.exists() and png.read_bytes().endswith(b"IEND\xaeB`\x82"),
             f"frame completo {name}")
    assert png.read_bytes().startswith(header)
    copyfile(png, output / png.name)


def start_menu_pair(host, client, ai=False):
    for peer in host, client:
        peer.send("watch_menu")
    port = open_room(host)
    if ai:
        host.send("fill_ai", value=True)
    join(host, [client], port)
    host.send("start")
    snapshot = assert_racing(host, [client])
    return snapshot, str(client.state["race"]["local"])


def verify_role(peer, is_host):
    state = read_menu(peer)
    assert state["title"] == "MENU DA CORRIDA"
    assert state["content"] == ["Title", "Divider", "Buttons"]
    assert state["exit"] == ("ENCERRAR SALA" if is_host else "SAIR DA PARTIDA")
    assert state["main"] and not state["restart"] and state["focus"] == "Continue"
    assert state["cursor"] == 0 and state["item_slot"]


def verify_options(client, host, settings, output):
    button(client, "%OptionsButton")
    assert client.state["race"]["rules"]["options"] and read_menu(client)["focus"] == "Audio"
    old_host_music = read_menu(host)["music"]
    client.send("race_menu_audio", music=0.37, effects=0.53)
    button(client, "Options/Tabs/Video")
    assert read_menu(client)["options_tab"] == 1
    host_shake = read_menu(host)["shake"]
    for enabled in (False, True):
        button(client, "Options/Pages/Video/ShakeRow/Shake", "keyboard")
        assert read_menu(client)["shake"] == enabled
        assert read_menu(host)["shake"] == host_shake
    if output is not None:
        initial = read_menu(client)["fullscreen"]
        for expected in (not initial, initial):
            button(client, "Options/Pages/Video/Row/Fullscreen", "keyboard")
            observe(client, lambda r: menu(r)["fullscreen"] == expected, "interruptor de tela cheia")
    button(client, "Options/Tabs/Controls")
    assert read_menu(client)["options_tab"] == 2
    capture(client, output, "05-opcoes-durante-a-lan")
    button(client, ".", binding="accelerate")
    assert read_menu(client)["dialog"] == 1
    key(client, "S", True)
    key(client, "S", False)
    assert read_menu(client)["dialog_title"] == "TECLA EM USO"
    client.send("esc")
    assert read_menu(client)["dialog"] == 0 and client.state["race"]["rules"]["options"]
    key(client, "Escape", True, echo=True)
    assert client.state["race"]["rules"]["options"]
    button(client, ".", binding="accelerate")
    key(client, "E", True)
    key(client, "E", False)
    assert read_menu(client)["accelerate"] == ord("E") and read_menu(host)["accelerate"] == ord("W")
    button(client, "Options/Pages/Controls/Restore")
    assert read_menu(client)["dialog"] == 2 and read_menu(client)["focus"] == "Cancel"
    client.send("esc")
    assert read_menu(client)["dialog"] == 0 and read_menu(client)["accelerate"] == ord("E")
    pad(client, "B", True)
    pad(client, "B", False)
    assert read_menu(client)["main"] and read_menu(client)["focus"] == "OptionsButton"
    assert read_menu(host)["music"] == old_host_music
    saved = ConfigParser()
    saved.read(settings, encoding="utf-8")
    assert saved.getfloat("audio", "music") == 0.37 and saved.getfloat("audio", "sfx") == 0.53
    assert saved.getint("controls", "accelerate") == ord("E")


def verify_hold(host, peer, local, trigger, pressed, release, close, throttle=1):
    pressed(peer)
    observe(host, lambda r: r["karts"][local]["throttle"] == throttle, f"{trigger} ativa no host")
    peer.send("esc")
    neutral = observe(host, lambda r: r["karts"][local]["throttle"] == 0, f"{trigger} neutraliza")
    if peer is not host:
        assert menu(neutral)["received"][local] == [0, 0]
    closed_at = monotonic()
    close(peer)
    assert not read_menu(peer)["open"]
    sleep(0.32)
    after = host.read()["race"]["karts"][local]
    assert after["throttle"] == 0 and monotonic() - closed_at > 0.25
    if peer is not host:
        assert after["sequence"] > neutral["karts"][local]["sequence"]
    release(peer)
    pressed(peer)
    observe(host, lambda r: r["karts"][local]["throttle"] == throttle, f"{trigger} aceita nova pressão")
    release(peer)


def leave_confirmation(peer, is_host, output):
    button(peer, "%Exit")
    state = read_menu(peer)
    assert state["confirmation"] and state["focus"] == "Cancel"
    assert state["question"] == ("ENCERRAR A SALA?" if is_host else "SAIR DA PARTIDA?")
    assert state["message"] == ("Encerrar a sala para todos os jogadores?" if is_host
                                else "Deseja sair da partida atual?")
    capture(peer, output, "03-encerrar-sala" if is_host else "04-sair-da-partida")
    peer.send("esc")
    assert peer.state["phase"] == RACING and read_menu(peer)["main"]
    button(peer, "%Exit")
    button(peer, "%Confirm", "keyboard")


def test_menu(godot, output):
    with cluster(godot, graphical=output is not None) as spawn:
        host = spawn("host")
        settings = host.directory / "cliente-menu.cfg"
        with patch.dict(environ, PIXEL_BROS_TEST_SETTINGS=str(settings)):
            client = spawn("client")
        _, local = start_menu_pair(host, client, ai=True)
        host.send("mouse_hidden")
        for peer in host, client:
            peer.send("esc")
        verify_role(host, True)
        verify_role(client, False)
        key(host, "Escape", True, echo=True)
        assert read_menu(host)["main"]
        for peer in host, client:
            active = observe(peer, lambda r: r["active"], "contagem regressiva com menu aberto")
            assert menu(active)["main"] and not active["rules"]["paused"]
        capture(host, output, "01-menu-host")
        capture(client, output, "02-menu-cliente")
        baseline = client.read()["race"]
        client.send("esc")
        drive(client, "accelerate")
        both = observe(host, lambda r: r["karts"][local]["throttle"] == 1, "cliente dirige com menu do host")
        assert menu(both)["main"] and both["karts"]["1"]["throttle"] == 0
        drive(host, "accelerate")
        host.send("esc")
        if output is not None:  # O backend headless ignora alterações do cursor.
            assert read_menu(host)["cursor"] == 1
        drive(host)
        drive(host, "accelerate")
        client.send("esc")
        both = observe(host, lambda r: r["karts"][local]["throttle"] == 0
                       and r["karts"]["1"]["throttle"] == 1, "host dirige com menu do cliente")
        assert menu(both)["received"][local] == [0, 0]
        host.send("esc")
        started = monotonic()
        before = host.read()["race"]
        before_mirror = client.read()["race"]
        sleep(0.45)
        current = host.read()["race"]
        latest = client.read()["race"]
        for race in current, latest:
            assert menu(race)["main"] and not race["rules"]["paused"]
        for kart in current["karts"]["1"], current["karts"][local]:
            assert (kart["throttle"], kart["steer"]) == (0, 0)
        sent_neutral = current["karts"][local]["sequence"] - before["karts"][local]["sequence"]
        snapshot_ms = (latest["snapshot_time"] - before_mirror["snapshot_time"]) / 1000
        assert sent_neutral > 0 and snapshot_ms > 0 and menu(current)["received"][local] == [0, 0]
        assert latest["snapshot_time"] > baseline["snapshot_time"]
        assert dist(menu(baseline)["markers"]["-1"], menu(latest)["markers"]["-1"]) > 0.1
        assert any(speed(kart) > 10 for number, kart in current["karts"].items() if int(number) < 0)
        assert dist(both["karts"]["1"]["position"], current["karts"]["1"]["position"]) > 0.1
        print(f"  Menus simultâneos por {(monotonic() - started) * 1000:.0f} ms: "
              f"sequência neutra +{sent_neutral}, relógio de snapshots +{snapshot_ms:.0f} ms")
        checkpoint(host, 1, 0)
        for index in range(1, current["rules"]["checkpoints"]):
            checkpoint(host, 1, index)
        checkpoint(host, 1, 0)
        for peer in host, client:
            updated = observe(peer, lambda r: r["rules"]["state"]["progress"]["1"] > 1, "volta com menus abertos")
            assert menu(updated)["main"]
            assert updated["rules"]["hud_rank"] == f'{updated["rules"]["rank"]}º'
        assert host.read()["race"]["rules"]["hud_lap"] == "2/3"
        print("OK - menus simultâneos, contagem, IA, inércia, voltas, posição, minimapa, snapshots e inputs neutros")
        drive(host)
        drive(client)
        verify_options(client, host, settings, output)
        for peer in host, client:
            peer.send("esc")
        capture(host, output, "06-hud-sem-botoes")
        verify_hold(host, host, "1", "seta Cima", lambda p: key(p, "Up", True),
                    lambda p: key(p, "Up", False), lambda p: button(p, "%Continue"))
        verify_hold(host, client, local, "tecla remapeada", lambda p: key(p, "E", True),
                    lambda p: key(p, "E", False), lambda p: p.send("esc"))
        for peer, number in (host, "1"), (client, local):
            verify_hold(host, peer, number, "gatilho de gamepad", lambda p: axis(p, 5, 1.0),
                        lambda p: axis(p, 5, 0.0), lambda p: (pad(p, "A", True), pad(p, "A", False)))
            verify_hold(host, peer, number, "freio", lambda p: key(p, "Down", True),
                        lambda p: key(p, "Down", False), lambda p: p.send("esc"), throttle=-1)
            axis(peer, 0, -1.0)
            observe(host, lambda r: r["karts"][number]["steer"] == -1, "eixo de direção")
            peer.send("esc")
            peer.send("esc")
            observe(host, lambda r: r["karts"][number]["steer"] == 0, "eixo contido na retomada")
            axis(peer, 0, 0.0)
            axis(peer, 0, -1.0)
            observe(host, lambda r: r["karts"][number]["steer"] == -1, "nova direção após centrar")
            axis(peer, 0, 0.0)
        print("OK - mouse, teclado, gamepad, remapeamento, conflitos, cursor, repetição e retomada segura")
        client.send("race_options", value=True)
        button(client, "Options/Tabs/Controls")
        button(client, "Options/Pages/Controls/Restore")
        button(client, "Options/ControlsDialog/Card/Content/Buttons/Confirm", "keyboard")
        assert read_menu(client)["accelerate"] == ord("W")
        button(client, "Options/Exit")
        leave_confirmation(client, False, output)
        assert_offline(client)
        assert roster(host, [])["phase"] == RACING
        observe(host, lambda r: local not in menu(r)["markers"], "marcador do cliente removido")
        assert host.read()["race"]["active"]
        host.send("esc")
        leave_confirmation(host, True, output)
        assert_offline(host)
    print("OK - opções locais e persistência, confirmação e cancelamento para host e cliente, corrida preservada")


def test_results(godot):
    with cluster(godot) as spawn:
        host, client, confirming = [spawn(label) for label in ("host", "client", "confirming")]
        clients = [client, confirming]
        for peer in host, *clients:
            peer.send("watch_menu")
        create_match(host, clients)
        local, last = [int(peer.state["race"]["local"]) for peer in clients]
        for racer in 1, local, last:
            checkpoint(host, racer, 0)
        host.send("esc")
        pad(host, "A", True)
        lap_sequence(host, clients, 1, 3, [1])
        result = observe(host, lambda r: r["rules"]["results"], "resultado cobre menu")["rules"]
        assert not result["menu"]["open"] and not result["retry"]
        assert result["menu"]["local_rows"] == 1 and result["menu"]["results_leave"] == "ENCERRAR SALA"
        pad(host, "A", False)
        key(host, "Space", True, echo=True)
        key(host, "Space", False)
        assert host.state["phase"] == RACING
        client.send("race_options", value=True)
        music = 0.42 if read_menu(client)["music"] != 0.42 else 0.46
        client.send("race_menu_audio", music=music, effects=read_menu(client)["effects"])
        button(client, "Options/Tabs/Controls", "keyboard")
        button(client, ".", "keyboard", binding="accelerate")
        assert read_menu(client)["dialog"] == 1
        confirming.send("esc")
        button(confirming, "%Exit", "keyboard")
        assert read_menu(confirming)["confirmation"]
        lap_sequence(host, clients, local, 3, [1, local])
        assert read_menu(client)["music"] == music
        lap_sequence(host, clients, last, 3, [1, local, last])
        for peer in host, *clients:
            result = observe(peer, lambda r: len(r["rules"]["rows"]) == 3, "chegada posterior")["rules"]
            assert result["results"] and not result["options"] and not result["retry"]
            assert not result["menu"]["open"] and not result["menu"]["confirmation"] and result["menu"]["dialog"] == 0
            assert result["menu"]["focus"] == "Back" and result["menu"]["local_rows"] == 1
        assert read_menu(client)["results_leave"] == "SAIR DA SALA"
        client.send("esc")
        assert client.state["phase"] == RACING and not read_menu(client)["open"]
    print("OK - resultados assumem menu, captura e confirmação, preservam ajustes e exigem novo acionamento")


def test_disconnects(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host"), spawn("client")
        for layer in ("menu", "options", "capture", "restore", "confirmation"):
            snapshot, _ = start_menu_pair(host, client)
            observe(host, lambda r: r["active"], "largada")
            client.send("esc")
            if layer in ("options", "capture", "restore"):
                button(client, "%OptionsButton", "keyboard")
                assert client.state["race"]["rules"]["options"]
                if layer != "options":
                    button(client, "Options/Tabs/Controls", "keyboard")
                    if layer == "capture":
                        button(client, ".", "keyboard", binding="accelerate")
                    else:
                        button(client, "Options/Pages/Controls/Restore", "keyboard")
                    assert read_menu(client)["dialog"] == (1 if layer == "capture" else 2)
            elif layer == "confirmation":
                button(client, "%Exit", "keyboard")
                assert read_menu(client)["confirmation"]
            else:
                assert read_menu(client)["main"]
            if layer == "capture":
                if not is_online():
                    client.send("shorten_enet_timeout")
                host.process.kill()
                host.process.wait(timeout=5)
                host = spawn("novo-host")
            else:
                host.send("race_leave")
                assert_offline(host)
                host.await_state(lambda s: s["scene"] == MENU, "retorno do host")
            assert_offline(client, timeout=45 if is_online() and layer == "capture" else 12)
            client.await_state(lambda s: s["scene"] == MENU, f"recuperação com {layer}")
            assert not client.state["snapshot"] and snapshot["phase"] == RACING
            print(f"OK - desconexão e retorno com {layer}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    parser.add_argument("--captures", type=Path, help="usa janelas gráficas e salva as seis capturas")
    parser.add_argument("--suite", choices=("all", "menu", "results", "disconnects"), default="all")
    add_transport_option(parser)
    args = parser.parse_args()
    environ["PBR_TEST_TRANSPORT"] = args.transport
    if args.captures is not None:
        args.captures.mkdir(parents=True, exist_ok=True)
    if args.suite in ("all", "menu"):
        test_menu(args.godot, args.captures)
    if args.suite in ("all", "results"):
        test_results(args.godot)
    if args.suite in ("all", "disconnects"):
        test_disconnects(args.godot)


if __name__ == "__main__":
    main()
