"""Executa o lobby LAN em processos Godot headless na interface de loopback."""

import argparse
from contextlib import contextmanager
import ipaddress
import json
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


def wait_for(check, description, timeout=12):
    deadline = monotonic() + timeout
    while monotonic() < deadline:
        result = check()
        if result:
            return result
        sleep(0.04)
    raise AssertionError(f"Tempo limite aguardando {description}")


def free_udp_port():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


class Peer:
    def __init__(self, godot, directory, label, graphical=False):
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
        with self.console.open("wb") as console:
            self.process = subprocess.Popen(
                args, stdout=console, stderr=subprocess.STDOUT,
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
def cluster(godot, graphical=False):
    with TemporaryDirectory(prefix="pbr-lobby-") as temp:
        peers = []

        def spawn(label):
            peer = Peer(godot, Path(temp), label, graphical)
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
    port = free_udp_port()
    host.send("host", port=port, name="Host", **settings)
    state = host.await_state(lambda item: item["phase"] == OPEN, "abertura da sala")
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
        outsider.send("join", port=port, name="Excedente", connection_timeout=0.8)
        assert_offline(outsider, "failure")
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
        assert_offline(client)
        assert host.read()["snapshot"] == baseline
        host.send("leave")
        host.send("raw_host", port=port)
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
        client.send("shorten_enet_timeout")
        host.process.kill()
        host.process.wait(timeout=5)
        assert_offline(client, "ending", timeout=24)
        assert client.state["ending"]
        other_host = spawn("other_host")
        other_host.send("host", port=port, name="Novo Host")
        client.send("join", port=port, name="Cliente Novo")
        new = roster(other_host, [client])
        assert new["room_id"] != old["room_id"]
        ready_all(other_host, [client])
        other_host.send("start")
        original_match = assert_racing(other_host, [client])
        outsider = spawn("outsider")
        outsider.send("join", port=port, name="Atrasado", connection_timeout=0.8)
        assert_offline(outsider)
        assert outsider.state["failure"] and not any(state["phase"] == OPEN for state in outsider.history)
        assert other_host.read()["snapshot"] == original_match
        other_host.send("leave")
        assert_offline(client)
        other_host.send("host", port=port, name="Anfitrião")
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True, help="Executável nativo do Godot")
    args = parser.parse_args()
    scenarios = (
        ("2–6 participantes, lotação, RPCs, prontidão, karts e início com seis", test_room),
        ("validação e timeout de admissão em ambos os lados", test_admission),
        ("timeout de preparação, autorização e confirmação", test_start_timeouts),
        ("queda do host, reuso, início com dois e bloqueio de entrada", test_host_loss_and_restart),
        ("menu principal, Multiplayer, Options, seleção e início single-player", test_menu),
        ("formulário de entrada, colagem de IPv4 e validação ao conectar", test_join_form),
        ("prioridade do primeiro comando do menu, entradas concorrentes e recuperação", test_menu_navigation),
    )
    for description, test in scenarios:
        test(args.godot)
        print(f"OK - {description}", flush=True)
    print(f"{len(scenarios)} cenários passaram.", flush=True)


if __name__ == "__main__":
    main()
