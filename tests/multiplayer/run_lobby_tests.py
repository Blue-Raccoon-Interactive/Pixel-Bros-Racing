"""Executa o lobby LAN ou online em processos Godot headless na interface de loopback."""

import argparse
from contextlib import contextmanager
import ipaddress
import json
import os
import re
from pathlib import Path
import socket
import subprocess
from tempfile import TemporaryDirectory
from time import monotonic, sleep


ROOT = Path(__file__).resolve().parents[2]
OPEN, PREPARING, AUTHORIZING, LOADING, RACING = range(3, 8)
LAN_RACE = "res://scenes/race/lan_race.tscn"
MAIN = "res://scenes/main/main_menu.tscn"
MENU = "res://scenes/ui/multiplayer_menu.tscn"
SINGLE_PLAYER = "res://scenes/ui/selection.tscn"
SINGLE_RACE = "res://scenes/race/race_test.tscn"
PREFIX = "LOBBY_STATE "
TEST_PASSWORD = "teste-local-56"
TRACKER = ROOT / "tools/online_tube/tracker"


def is_online():
    return os.environ.get("PBR_TEST_TRANSPORT") == "online"


def add_transport_option(parser):
    parser.add_argument("--transport", choices=("lan", "online"), default="lan")


def wait_for(check, description, timeout=12):
    deadline = monotonic() + timeout
    while monotonic() < deadline:
        result = check()
        if result:
            return result
        sleep(0.04)
    raise AssertionError(f"Tempo limite aguardando {description}")


def free_port(kind=socket.SOCK_DGRAM):
    with socket.socket(socket.AF_INET, kind) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class Peer:
    def __init__(self, godot, directory, label, graphical=False, tracker_url=None):
        self.directory = directory
        self.label = label
        self.log = directory / f"{label}.log"
        self.console = directory / f"{label}.txt"
        self.sequence = 0
        self.state = {}
        self.history = []
        self.offset = 0
        display_args = ["--windowed", "--resolution", "960x540"] if graphical else ["--headless"]
        args = [
            godot, *display_args, "--max-fps", "60", "--path", str(ROOT),
            "--log-file", str(self.log), "--script", "res://tests/multiplayer/lobby_peer.gd",
            "--", str(directory), label,
        ]
        env = os.environ.copy()
        if tracker_url:
            env["PBR_TUBE_TRACKER"] = tracker_url
            for name in ("PBR_STUN_URLS", "PBR_TURN_URL", "PBR_TURN_CREDENTIALS_URL",
                         "PBR_TURN_USER", "PBR_TURN_CREDENTIAL"):
                env.pop(name, None)
        with self.console.open("wb") as console:
            self.process = subprocess.Popen(
                args, stdout=console, stderr=subprocess.STDOUT, env=env,
                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
            )

    def read(self):
        if not self.log.exists():
            return self.state
        with self.log.open("rb") as stream:
            stream.seek(self.offset)
            for line in stream:
                if not line.endswith(b"\n"):
                    break
                self.offset += len(line)
                message = line.decode("utf-8", errors="replace").strip()
                if message.startswith(("SCRIPT ERROR:", "ERROR: Parse Error")):
                    raise AssertionError(f"{self.label} - {message}")
                if message.startswith(PREFIX):
                    self.state = json.loads(message[len(PREFIX):])
                    self.history.append(self.state)
        return self.state

    def await_state(self, predicate, description, timeout=12):
        def check():
            state = self.read()
            if self.process.poll() is not None:
                raise AssertionError(f"{self.label} saiu com código {self.process.returncode}")
            return state if state and predicate(state) else None

        return wait_for(check, f"{description} em {self.label}", timeout)

    def send(self, action, **args):
        self.sequence += 1
        path = self.directory / f"{self.label}-{self.sequence}.json"
        staging = path.with_suffix(".tmp")
        if is_online() and action in ("host", "join", "raw_join", "raw_host", "raw_admission"):
            args.setdefault("password", TEST_PASSWORD)
            args["online"] = True
        staging.write_text(json.dumps({"action": action, **args}), encoding="utf-8")
        staging.replace(path)
        if action != "quit":
            self.await_state(lambda state: state["sequence"] >= self.sequence, action)

    def stop(self):
        if self.process.poll() is None:
            self.send("quit")
            try:
                self.process.wait(timeout=4)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()

    def diagnostics(self):
        if self.state:
            print(f"{self.label} último estado: {self.state}")
        for path in (self.log, self.console):
            if path.exists():
                messages = [
                    line for line in path.read_text(encoding="utf-8", errors="replace").splitlines()
                    if not line.startswith(PREFIX)
                ]
                if messages:
                    print(f"{path.name}:\n" + "\n".join(messages[-18:]))


@contextmanager
def private_tracker(godot, directory):
    if not is_online():
        yield None
        return
    port = free_port(socket.SOCK_STREAM)
    log = directory / "tracker.log"
    args = [godot, "--headless", "--max-fps", "60", "--path", str(TRACKER),
            "--log-file", str(log), "--script", "res://tube_tracker.gd", "--", f"--port={port}"]
    console_path = directory / "tracker.txt"
    with console_path.open("wb") as console:
        process = subprocess.Popen(args, stdout=console, stderr=subprocess.STDOUT,
                                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    try:
        def ready():
            if process.poll() is not None:
                raise AssertionError(f"Tracker saiu com código {process.returncode}")
            return "SIGNAL_READY" in console_path.read_text(encoding="utf-8", errors="replace")

        wait_for(ready, "tracker privado")
        yield f"ws://127.0.0.1:{port}"
    except Exception:
        print(console_path.read_text(encoding="utf-8", errors="replace"))
        raise
    finally:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=5)


@contextmanager
def cluster(godot, graphical=False):
    with TemporaryDirectory(prefix="pbr-lobby-") as temp, private_tracker(godot, Path(temp)) as tracker_url:
        peers = []

        def spawn(label):
            peer = Peer(godot, Path(temp), label, graphical, tracker_url)
            peers.append(peer)
            peer.await_state(lambda state: state["phase"] == 0, "inicialização")
            return peer

        try:
            yield spawn
        except Exception:
            for peer in peers:
                peer.diagnostics()
            raise
        finally:
            for peer in peers:
                if peer.process.poll() is None:
                    peer.stop()


def open_room(host, **settings):
    port = settings.pop("port", None) or free_port()
    name = settings.pop("name", "Host")
    host.send("host", port=port, name=name, **settings)
    state = host.await_state(lambda item: item["phase"] == OPEN, "abertura da sala")
    assert state["peer_id"] == 1
    if is_online():
        assert state["peer_class"] == "WebRTCMultiplayerPeer"
        assert not state["endpoints"] and re.fullmatch(r"[a-zA-Z0-9]{5}", state["invite"])
        return state["invite"]
    assert state["peer_class"] == "ENetMultiplayerPeer"
    assert f"127.0.0.1:{port}" in state["endpoints"]
    for endpoint in state["endpoints"]:
        address, listed_port = endpoint.split(":")
        assert ipaddress.ip_address(address).version == 4 and int(listed_port) == port
    return port


def converge(host, clients, predicate, description):
    expected = host.await_state(
        lambda state: bool(state["snapshot"]) and predicate(state["snapshot"]), description,
    )["snapshot"]
    for client in clients:
        client.await_state(lambda state: state["snapshot"] == expected, description)
    return expected


def roster(host, clients):
    return converge(
        host, clients, lambda snapshot: len(snapshot["players"]) == len(clients) + 1,
        f"lista sincronizada com {len(clients) + 1} participantes",
    )


def ready_all(host, clients):
    for peer in [host, *clients]:
        peer.send("ready", value=True)
        peer.await_state(lambda state: state["local"].get("ready") is True, "prontidão")
    host.await_state(lambda state: state["started_allowed"], "permissão de início")


def assert_offline(peer, field=None, message="", timeout=12):
    return peer.await_state(
        lambda state: state["phase"] == 0 and state["network"] == 0
        and state["peer_class"] == "OfflineMultiplayerPeer" and not state["invite"]
        and not state["snapshot"] and not state["local"] and not state["endpoints"]
        and (field is None or message in state[field]),
        "limpeza da sessão", timeout,
    )


def assert_racing(host, clients):
    snapshot = converge(host, clients, lambda value: value["phase"] == RACING, "início sincronizado")
    assert snapshot["room_id"] > 0 and snapshot["start_id"] > 0
    for peer in [host, *clients]:
        peer.await_state(lambda state: state["scene"] == LAN_RACE, "cena de corrida LAN")
        phases = [state["phase"] for state in peer.history]
        assert PREPARING in phases and AUTHORIZING in phases and LOADING in phases, peer.label
    return snapshot


def test_room(godot):
    with cluster(godot) as spawn:
        host = spawn("host")
        port = open_room(host)
        first = host.state["snapshot"]
        host.send("ready", value=True)
        host.send("start")
        assert host.state["phase"] == OPEN and not host.state["started_allowed"]
        clients = []
        for number in range(1, 6):
            client = spawn(f"player{number}")
            clients.append(client)
            client.send("join", port=port, name=f"Jogador {number}")
            full = roster(host, clients)
            assert len({player["slot"] for player in full["players"].values()}) == number + 1
            assert len({player["kart_id"] for player in full["players"].values()}) == 1
            assert not any(player["ready"] for player in full["players"].values())
            assert full["room_id"] == first["room_id"]
        outsider = spawn("outsider")
        outsider.send("join", port=port, name="Excedente", connection_timeout=10 if is_online() else 0.8)
        assert_offline(outsider, "failure", "cheia ou fechada" if is_online() else "")
        assert outsider.state["failure"]
        assert roster(host, clients) == full
        outsider.stop()

        client = clients[0]
        client.send("invalid_requests")
        client.send("track", track=full["track_id"])
        client.send("start")
        host.send("track", track="pista_inexistente")
        assert roster(host, clients) == full
        client.send("ready", value=True)
        client.await_state(lambda state: state["local"].get("ready"), "pronto antes de trocar kart")
        client.send("kart", index=1)
        kart = client.await_state(lambda state: not state["local"].get("ready"), "kart alterado")["local"]["kart_id"]
        after_kart = converge(
            host, clients, lambda value: any(p["kart_id"] == kart for p in value["players"].values()),
            "kart sincronizado",
        )
        assert kart != full["players"]["1"]["kart_id"] and after_kart["revision"] > full["revision"]
        host.send("start")
        assert host.state["phase"] == OPEN and not host.state["started_allowed"]
        ready_all(host, clients)
        client.send("start")
        assert roster(host, clients)["phase"] == OPEN
        client.send("kart", index=0)
        reset = converge(
            host, clients, lambda value: not any(p["kart_id"] == kart for p in value["players"].values()),
            "invalidação da prontidão individual",
        )
        assert sum(player["ready"] for player in reset["players"].values()) == 5
        departing = clients.pop()
        departing.send("leave")
        assert_offline(departing)
        reduced = roster(host, clients)
        assert not any(player["ready"] for player in reduced["players"].values())
        departing.send("join", port=port, name="Jogador voltou")
        clients.append(departing)
        assert "Jogador voltou" in {player["name"] for player in roster(host, clients)["players"].values()}
        host.send("fill_ai", value=True)
        converge(host, clients, lambda s: s["fill_with_ai"], "IA habilitada com sala cheia")
        ready_all(host, clients)
        host.send("watch_race")
        host.send("start")
        assert assert_racing(host, clients)["fill_with_ai"]
        full_grid = host.await_state(lambda s: s.get("race", {}).get("active"), "grade cheia sem IA")
        assert set(full_grid["race"]["karts"]) == set(full_grid["snapshot"]["players"])
        host.send("leave")
        for peer in [host, *clients]:
            assert_offline(peer)


def test_admission(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host"), spawn("client")
        port = open_room(host, admission_timeout=1.1)
        for name in ("x" * 17, "   ", "nome\ninválido"):
            client.send("join", port=port, name=name)
            assert_offline(client, "failure", "1 a 16 caracteres")
        baseline = host.state["snapshot"]
        for version, request_id, name in (("9", 9, "Válido"), (8, 9, "Válido"), (7, 9, "Válido"), (6, 9, "Válido"),
                                          (5, 9, "Válido"), (4, 9, "Válido"),
                                          (9, -1, "Válido"), (9, 9, [])):
            client.send("raw_join", port=port)
            client.await_state(lambda state: state["network"] == 3, "conexão sem admissão")
            client.send("pending_request", room_id=baseline["room_id"])
            client.send("raw_admission", version=version, request_id=request_id, name=name)
            assert_offline(client)
            assert host.read()["snapshot"] == baseline
        client.send("raw_join", port=port)
        client.await_state(lambda state: state["network"] == 3, "conexão sem pedido de admissão")
        if is_online():
            client.send("raw_admission", version=9, request_id=9, name="Sem senha", lan_rpc=True)
        assert_offline(client)
        assert host.read()["snapshot"] == baseline
        host.send("leave")
        host.send("raw_host", port=port)
        if is_online():
            port = host.await_state(lambda state: state["invite"], "código do host sem lobby")["invite"]
        client.send("join", port=port, name="Válido", admission_timeout=0.65)
        assert_offline(client, "failure", "Tempo limite para entrar na sala")
        assert any(state["phase"] == 2 for state in client.history)
        host.send("leave")


def test_start_timeouts(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host"), spawn("client")
        port = open_room(host, preparation_timeout=0.8, authorization_timeout=0.8, scene_timeout=0.8)
        client.send("join", port=port, name="Cliente")
        roster(host, [client])
        for phase, message in (
            (PREPARING, "preparação da partida"),
            (AUTHORIZING, "autorização da troca de cena"),
            (LOADING, "confirmação da troca de cena"),
        ):
            ready_all(host, [client])
            client.send("delay_phase", phase=phase)
            host.send("start")
            if phase == LOADING:
                assert_offline(host, "ending", message)
                assert_offline(client)
                assert all(state["phase"] != RACING for peer in [host, client] for state in peer.history)
            else:
                reopened = converge(
                    host, [client],
                    lambda state: state["phase"] == OPEN and message in state["notice"], message,
                )
                assert reopened["start_id"] == 0
                assert not any(player["ready"] for player in reopened["players"].values())


def test_host_loss_and_restart(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host"), spawn("client")
        port = open_room(host)
        client.send("join", port=port, name="Cliente")
        old = roster(host, [client])
        if not is_online():
            client.send("shorten_enet_timeout")
        host.process.kill()
        host.process.wait(timeout=5)
        assert_offline(client, "ending", timeout=45 if is_online() else 24)
        assert client.state["ending"]
        other_host = spawn("other_host")
        port = open_room(other_host, port=None if is_online() else port, name="Novo Host")
        client.send("join", port=port, name="Cliente Novo")
        new = roster(other_host, [client])
        assert new["room_id"] != old["room_id"]
        ready_all(other_host, [client])
        other_host.send("start")
        original_match = assert_racing(other_host, [client])
        outsider = spawn("outsider")
        outsider.send("join", port=port, name="Atrasado", connection_timeout=10 if is_online() else 0.8)
        assert_offline(outsider, "failure", "cheia ou fechada" if is_online() else "")
        assert outsider.state["failure"] and not any(state["phase"] == OPEN for state in outsider.history)
        assert other_host.read()["snapshot"] == original_match
        other_host.send("leave")
        assert_offline(client)
        port = open_room(other_host, port=None if is_online() else port, name="Anfitrião")
        client.send("join", port=port, name="Cliente")
        reopened = roster(other_host, [client])
        assert reopened["room_id"] != original_match["room_id"] and reopened["start_id"] == 0
        assert not any(player["ready"] for player in reopened["players"].values())


def test_menu(godot):
    with cluster(godot) as spawn:
        peer = spawn("menu")
        peer.send("main_menu")
        peer.await_state(lambda state: state["scene"] == MAIN and state["palette"], "menu com UIPalette")
        peer.send("multiplayer_button")
        peer.await_state(lambda state: state["scene"] == MENU, "fluxo pelo botão Multiplayer")
        peer.send("back_to_main")
        peer.await_state(lambda state: state["scene"] == MAIN, "retorno ao menu principal")
        peer.send("options")
        assert peer.state["options"]
        peer.send("close_options")
        assert not peer.state["options"]
        peer.send("single_player")
        peer.await_state(lambda state: state["scene"] == SINGLE_PLAYER, "seleção single-player")
        assert_offline(peer)
        peer.send("start_single_player")
        peer.await_state(lambda state: state["scene"] == SINGLE_RACE, "início da corrida single-player")
        assert_offline(peer)
        initial = peer.state["single_race"]
        assert initial["controller"] and initial["camera"]
        peer.send("watch_race")
        peer.send("drive", pressed=["accelerate"])
        peer.await_state(lambda state: state["single_race"]["speed"] > 80
                         and state["single_race"]["x"] > initial["x"] + 10, "movimento single-player")
        peer.send("drive", pressed=[])


def test_menu_navigation(godot):
    buttons = ["StartButton", "MultiplayerButton", "Options", "Exit"]

    def open_main(peer):
        peer.send("main_menu")
        peer.await_state(lambda state: state["scene"] == MAIN, "menu principal")

    def assert_locked(peer):
        state = peer.state
        assert state["scene"] == MAIN and not state["options"], state
        assert state["menu_controls"]["disabled"] == buttons, state
        assert state["menu_controls"]["timer_active"], state

    def await_unlocked(peer, description):
        return peer.await_state(
            lambda state: state["scene"] == MAIN and not state["options"]
            and not state["menu_controls"]["disabled"] and not state["menu_controls"]["timer_active"],
            description,
        )

    sequences = (
        ("StartButton", "MultiplayerButton", "mouse", "keyboard", SINGLE_PLAYER),
        ("MultiplayerButton", "StartButton", "keyboard", "mouse", MENU),
        ("StartButton", "Options", "keyboard", "mouse", SINGLE_PLAYER),
        ("MultiplayerButton", "Options", "mouse", "keyboard", MENU),
        ("StartButton", "StartButton", "mouse", "mouse", SINGLE_PLAYER),
        ("MultiplayerButton", "MultiplayerButton", "keyboard", "keyboard", MENU),
        ("StartButton", "Exit", "mouse", "keyboard", SINGLE_PLAYER),
    )
    with cluster(godot) as spawn:
        peer = spawn("navigation")
        for first, second, first_input, second_input, target in sequences:
            open_main(peer)
            peer.send("menu_sequence", first=first, second=second, first_input=first_input, second_input=second_input)
            assert_locked(peer)
            assert peer.state["menu_attempt"] == {"timer_preserved": True, "sound_preserved": True}
            peer.await_state(lambda state: state["scene"] == target, f"primeira ação {first} antes de {second}")

        open_main(peer)
        peer.send("options")
        assert peer.state["options"] and not peer.state["menu_controls"]["timer_active"]
        peer.send("close_options")
        await_unlocked(peer, "controles disponíveis ao voltar das opções")
        peer.send("multiplayer_button")
        peer.await_state(lambda state: state["scene"] == MENU, "multiplayer após voltar das opções")
        peer.send("back_to_main")
        peer.await_state(lambda state: state["scene"] == MAIN, "retorno do multiplayer")

        peer.send("fail_menu_scene")
        assert_locked(peer)
        recovered = await_unlocked(peer, "controles restaurados após falha no carregamento")
        assert recovered["menu_controls"]["focused"] == "StartButton", recovered
        peer.send("single_player")
        peer.await_state(lambda state: state["scene"] == SINGLE_PLAYER, "nova tentativa após falha")

        open_main(peer)
        peer.send("cancel_menu_navigation")
        assert_locked(peer)
        await_unlocked(peer, "controles restaurados após ocultar o menu durante a transição")
        peer.send("menu_sequence", first="Exit", second="StartButton")
        assert_locked(peer)
        assert peer.state["menu_attempt"] == {"timer_preserved": True, "sound_preserved": True}
        assert peer.process.wait(timeout=4) == 0


def test_join_form(godot):
    def open_join_form(peer):
        peer.send("main_menu")
        peer.await_state(lambda state: state["scene"] == MAIN, "menu principal")
        peer.send("multiplayer_button")
        peer.await_state(lambda state: state["scene"] == MENU, "menu multiplayer")
        peer.send("open_join_form")
        assert_form(peer, "", "7000")

    def assert_form(peer, address, port, status=""):
        expected = {"address": address, "port": port, "status": status}
        assert peer.state["join_form"] == expected, (peer.state["join_form"], expected)
        assert peer.state["network"] == 0 and peer.state["phase"] == 0

    invalid_address = "Informe o endereço IP do host."
    invalid_port = "Informe uma porta UDP entre 1 e 65535."
    with cluster(godot) as spawn:
        host, client = spawn("host"), spawn("client")
        port = open_room(host)
        open_join_form(client)
        client.send("fill_join_form", name="Cliente", port="9000")
        for address in ("127.0.0.1", "::1", "::ffff:127.0.0.1"):
            client.send("fill_join_form", address=address, paste="shortcut")
            assert_form(client, address, "9000")
        client.send("fill_join_form", port="0")
        client.send("submit_join_form")
        assert_form(client, "::ffff:127.0.0.1", "0", invalid_port)
        client.send("fill_join_form", address="127.0.0.1:0007000", paste="shortcut")
        assert_form(client, "127.0.0.1", "7000")
        for pasted_port in (7000, 1, 65535):
            client.send("fill_join_form", address=f" 127.0.0.1:{pasted_port} ", paste="shortcut")
            assert_form(client, "127.0.0.1", str(pasted_port))

        for address, status in (
            ("256.0.0.1:7000", invalid_address),
            ("127.0.0.1:7000:80", invalid_address),
            ("host.local", invalid_address),
            ("127.0.0.1:0", invalid_port),
            ("127.0.0.1:-1", invalid_port),
            ("127.0.0.1:65536", invalid_port),
            ("127.0.0.1:655350", invalid_port),
            ("127.0.0.1:18446744073709558616", invalid_port),
            ("127.0.0.1:7000x", invalid_port),
            ("127.0.0.1:", invalid_port),
        ):
            client.send("fill_join_form", address=address, paste="shortcut")
            assert_form(client, address, "65535", status)
            client.send("submit_join_form")
            assert_form(client, address, "65535", status)

        for manual_port in ("0", "65536", "655350", "abc"):
            client.send("fill_join_form", address="127.0.0.1", port=manual_port)
            client.send("submit_join_form")
            assert_form(client, "127.0.0.1", manual_port, invalid_port)

        client.send("fill_join_form", address=f"127.0.0.1:{port}", paste="menu")
        assert_form(client, "127.0.0.1", str(port))
        client.send("submit_join_form")
        roster(host, [client])

        # Um endereço digitado por inteiro também é tratado ao conectar.
        typed = spawn("typed")
        open_join_form(typed)
        endpoint = f"127.0.0.1:{port}"
        typed.send("fill_join_form", name="Digitado", address=endpoint, port="0")
        assert_form(typed, endpoint, "0")
        typed.send("submit_join_form")
        roster(host, [client, typed])


def enter_multiplayer(peer):
    peer.send("main_menu")
    peer.await_state(lambda s: s["scene"] == MAIN, "menu principal")
    peer.send("multiplayer_button")
    peer.await_state(lambda s: s["scene"] == MENU, "menu multiplayer")


def test_without_online_addons(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host-no-addons"), spawn("client-no-addons")
        for peer in (host, client):
            enter_multiplayer(peer)
            settings = {} if peer is host else {"code": "AbC23"}
            peer.send("online_form", name=peer.label, password=TEST_PASSWORD, **settings)
            assert_offline(peer, "failure", "Online indisponível nesta versão. Use a Rede Local para jogar.")
            assert peer.state["online_form"]["status"] == peer.state["failure"]
        client.send("join", port=open_room(host), name="Cliente")
        roster(host, [client])


def test_online_form(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host-form"), spawn("client-form")
        for peer in (host, client):
            enter_multiplayer(peer)
        host.send("online_form", name="Anfitrião", password=TEST_PASSWORD)
        invite = host.await_state(
            lambda s: s.get("invite_ui", {}).get("code"), "código exibido pelo lobby",
        )
        code = invite["invite"]
        assert invite["invite_ui"] == {"code": code, "read_only": True, "copy": True}
        baseline = invite["snapshot"]
        host.send("raw_host", port=0)
        assert host.state["snapshot"] == baseline and host.state["invite"] == code

        client.send("online_form", name="Cliente", code="inválido", password=TEST_PASSWORD)
        assert_offline(client, "failure", "cinco caracteres")
        assert client.state["online_form"]["secret"] and client.state["online_form"]["password_empty"]
        assert client.state["online_form"]["status"] == client.state["failure"]

        missing_code = "aaaaa" if code != "aaaaa" else "bbbbb"
        client.send("online_form", name="Cliente", code=missing_code, password=TEST_PASSWORD)
        assert client.state["online_form"]["cancel"] and client.state["network"] == 2
        client.send("back_to_main")
        assert_offline(client)
        assert "online_form" not in client.state

        client.send("online_form", name="Cliente", code=code, password="incorreta")
        assert_offline(client, "failure", "Senha da sala incorreta.")
        assert client.state["online_form"]["password_empty"]
        assert host.read()["snapshot"] == baseline

        client.send("online_form", name="Cliente", code=code, password=TEST_PASSWORD)
        joined = roster(host, [client])
        assert set(joined["players"]) == {"1", str(client.state["peer_id"])}
        assert TEST_PASSWORD not in json.dumps(joined)
        assert client.state["peer_class"] == "WebRTCMultiplayerPeer"
        host.send("leave")
        assert_offline(host)
        assert_offline(client)
        client.send("join", name="Cliente", port=missing_code, connection_timeout=0.7)
        assert_offline(client, "failure", "Tempo limite de conexão")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, help="Executável nativo do Godot")
    add_transport_option(parser)
    parser.add_argument("--without-online-addons", action="store_true",
                        help="verifica o aviso Online e o reuso LAN numa cópia sem os addons")
    args = parser.parse_args()
    os.environ["PBR_TEST_TRANSPORT"] = args.transport
    if args.without_online_addons:
        if is_online():
            parser.error("Execute este teste com --transport lan.")
        test_without_online_addons(args.godot)
        print("OK - aviso de complementos ausentes, estado offline e reuso LAN", flush=True)
        return
    scenarios = (
        ("2–6 participantes, lotação, RPCs, prontidão, karts e início com seis", test_room),
        ("validação e timeout de admissão em ambos os lados", test_admission),
        ("timeout de preparação, autorização e confirmação", test_start_timeouts),
        ("queda do host, reuso, início com dois e bloqueio de entrada", test_host_loss_and_restart),
        ("menu principal, Multiplayer, Options, seleção e início single-player", test_menu),
        ("formulário de entrada, colagem de IPv4 e validação ao conectar", test_join_form),
        ("prioridade do primeiro comando do menu, entradas concorrentes e recuperação", test_menu_navigation),
    )
    if is_online():
        scenarios = tuple(entry for entry in scenarios if entry[1] != test_join_form)
        scenarios += (("código, senha, cancelamento e reuso via interface", test_online_form),)
    for description, test in scenarios:
        test(args.godot)
        print(f"OK - {description}", flush=True)
    print(f"{len(scenarios)} cenários passaram.", flush=True)


if __name__ == "__main__":
    main()
