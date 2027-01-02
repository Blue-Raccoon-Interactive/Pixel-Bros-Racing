"""Valida o fluxo Online e captura telas de janelas reais do Godot."""

import argparse
from pathlib import Path
import socket
from tempfile import TemporaryDirectory
from unittest.mock import patch

from run_lan_menu_tests import capture
from run_lobby_tests import (
    Peer, TEST_PASSWORD, assert_offline, assert_racing, cluster, enter_multiplayer,
    free_port, ready_all, roster, wait_for,
)


def test_online_ui(godot, captures):
    with cluster(godot, graphical=True) as spawn:
        host, client = spawn("host-ui"), spawn("client-ui")
        for peer in host, client:
            enter_multiplayer(peer)
            assert not peer.state["transport_online"]
        host.send("ui_button", node="OnlineMode", input="mouse")
        assert host.state["transport_online"] and "DESENVOLVIMENTO" in host.state["transport_message"]
        host.send("ui_button", node="LocalMode", input="keyboard")
        assert not host.state["transport_online"]
        host.send("ui_button", node="OnlineMode", input="controller")
        assert host.state["transport_online"]
        capture(host, captures, "01-seletor-rede-local-online")

        host.send("ui_button", node="CreateRoomAction", input="keyboard")
        assert host.state["online_form"]["secret"]
        capture(host, captures, "02-criar-sala-online")
        host.send("online_form", name="Anfitrião", password=TEST_PASSWORD)
        code = host.await_state(lambda s: s.get("invite_ui", {}).get("code"), "convite")["invite"]

        client.send("ui_button", node="OnlineMode", input="mouse")
        client.send("ui_button", node="JoinRoomAction", input="controller")
        client.send("online_form", name="Piloto 2", code=code, password=TEST_PASSWORD, submit=False)
        assert client.state["online_form"]["secret"]
        capture(client, captures, "03-entrar-com-convite")
        client.send("online_form", name="Piloto 2", code=code, password=TEST_PASSWORD)
        roster(host, [client])
        for peer in host, client:
            peer.await_state(lambda s: s.get("invite_ui", {}).get("code") == code, "convite no lobby")
            peer.send("copy_invite")
            assert peer.state["copied_invite"] == code

        def measured_latency():
            client.send("ui_status")
            return client.state.get("latency_ui")

        wait_for(measured_latency, "latência no lobby")
        host.send("fill_ai", value=True)
        capture(host, captures, "04-lobby-online")
        client.send("watch_race")
        ready_all(host, [client])
        host.send("start")
        assert_racing(host, [client])
        client.await_state(lambda state: state.get("race", {}).get("active"), "largada")
        capture(client, captures, "05-corrida-online")


def test_unavailable(godot, captures):
    with TemporaryDirectory(prefix="pbr-online-ui-") as temp:
        port = free_port(socket.SOCK_STREAM)
        peer = Peer(godot, Path(temp), "offline-ui", graphical=True, tracker_url=f"ws://127.0.0.1:{port}")
        try:
            enter_multiplayer(peer)
            peer.send("online_form", name="Piloto", code="Ab12c", password=TEST_PASSWORD)
            assert_offline(peer, "failure", "O serviço Online não respondeu.", timeout=15)
            capture(peer, captures, "06-falha-de-conexao")
        except Exception:
            peer.diagnostics()
            raise
        finally:
            peer.stop()

    with TemporaryDirectory(prefix="pbr-online-unconfigured-") as temp:
        with patch.dict("os.environ", {"PBR_TUBE_TRACKER": ""}):
            peer = Peer(godot, Path(temp), "unconfigured")
        try:
            enter_multiplayer(peer)
            peer.send("ui_button", node="OnlineMode", input="keyboard")
            assert "Online indisponível" in peer.state["transport_message"]
            peer.send("online_form", name="Piloto", password=TEST_PASSWORD)
            assert_offline(peer, "failure", "Online indisponível nesta versão.")
        finally:
            peer.stop()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    parser.add_argument("--captures", type=Path, required=True)
    args = parser.parse_args()
    args.captures.mkdir(parents=True, exist_ok=True)
    with patch.dict("os.environ", {"PBR_TEST_TRANSPORT": "online"}):
        test_online_ui(args.godot, args.captures)
        test_unavailable(args.godot, args.captures)
    print("OK - seleção com mouse, teclado e controle; dois pilotos, convite, cópia, latência e corrida")
    print("OK - tracker indisponível, versão sem endpoint e seis capturas reais")


if __name__ == "__main__":
    main()
