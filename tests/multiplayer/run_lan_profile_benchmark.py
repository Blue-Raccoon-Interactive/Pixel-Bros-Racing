"""Compara frequências LAN em instâncias locais. Requer psutil para medir CPU."""

import argparse
from collections import Counter
from contextlib import ExitStack, contextmanager
from dataclasses import dataclass, replace
from heapq import heappop, heappush
import json
from math import dist, pi
from pathlib import Path
from random import Random
from select import select
import socket
import subprocess
from tempfile import TemporaryDirectory
from threading import Event, Thread
from time import monotonic, sleep
from traceback import print_exc

import psutil

from run_lan_race_tests import begin, drive, observe, speed
from run_lobby_tests import MENU, RACING, ROOT, Peer, assert_offline, open_room, ready_all, roster


@dataclass(frozen=True)
class Profile:
    input_hz: int
    snapshot_hz: int
    local_buffer_ms: int
    remote_buffer_ms: int
    smooth_client_camera: bool = False

    def settings(self):
        return {
            **vars(self),
            "input_messages_per_second": self.input_hz * 1.5,
            "input_burst": self.input_hz // 5,
            "input_expiry_ms": 250,
        }


PROFILES = {
    "atual": Profile(30, 20, 50, 100),
    "A": Profile(60, 30, 33, 100),
    "B": Profile(60, 60, 16, 50),
}


class BenchPeer(Peer):
    def __init__(self, godot, directory, label, graphical):
        self.directory = directory
        self.label = label
        self.log = directory / f"{label}.log"
        self.console = directory / f"{label}.txt"
        self.sequence = self.offset = 0
        self.state = {}
        self.history = []
        display = ["--windowed", "--resolution", "960x540"] if graphical else ["--headless"]
        if graphical and label != "host":
            display += ["--position", "350,50"]
        args = [godot, *display, "--max-fps", "60", "--path", str(ROOT), "--log-file", str(self.log),
                "--script", "res://tests/multiplayer/lan_profile_peer.gd", "--", str(directory), label,
                str(directory / "profile.json")]
        with self.console.open("wb") as console:
            self.process = subprocess.Popen(args, stdout=console, stderr=subprocess.STDOUT,
                                            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))

    def command(self, action, **data):
        self.sequence += 1
        path = self.directory / f"{self.label}-bench-{self.sequence}.json"
        staging = path.with_suffix(".tmp")
        staging.write_text(json.dumps({"action": action, **data}), encoding="utf-8")
        staging.replace(path)

    def command_done(self):
        self.await_state(lambda state: state["sequence"] >= self.sequence, "comando de medição")

    def trace(self):
        file = self.directory / self.state["race"]["trace"]
        return json.loads(file.read_text(encoding="utf-8"))


@contextmanager
def room(godot, profile, graphical):
    with TemporaryDirectory(prefix="pbr-profile-") as directory:
        directory = Path(directory)
        settings = profile.settings() if profile is not None else {}
        (directory / "profile.json").write_text(json.dumps(settings), encoding="utf-8")
        peers = []

        def spawn(label):
            peer = BenchPeer(godot, directory, label, graphical)
            peers.append(peer)
            peer.await_state(lambda state: state["phase"] == 0, "inicialização")
            return peer

        try:
            yield spawn
        except Exception:
            for peer in peers:
                print(f"{peer.label}: fase={peer.state.get('phase')}, aviso={peer.state.get('failure')}")
                if peer.log.exists():
                    errors = [line for line in peer.log.read_text(encoding="utf-8", errors="replace").splitlines()
                              if line.startswith(("ERROR:", "SCRIPT ERROR:"))]
                    print("\n".join(errors[-5:]))
            raise
        finally:
            for peer in peers:
                if peer.state:
                    peer.stop()
                elif peer.process.poll() is None:
                    peer.process.kill()
                    peer.process.wait()


@contextmanager
def relay(port, client_count, degraded, seed, blocked_downlinks=None):
    """Encaminha UDP por cliente em loopback e mede bytes do payload UDP/ENet."""
    target = ("127.0.0.1", port)
    stop, blackout = Event(), Event()
    totals = Counter()
    with ExitStack() as stack:
        sockets = [stack.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM)) for _ in range(client_count)]
        for sock in sockets:
            sock.bind(("127.0.0.1", 0))
        random = {(sock, direction): Random(seed + 2 * index + (direction == "down"))
                  for index, sock in enumerate(sockets) for direction in ("up", "down")}

        def forward():
            queue, addresses = [], {}
            serial = 0
            while not stop.is_set():
                now = monotonic()
                while queue and queue[0][0] <= now:
                    _, _, sock, destination, packet = heappop(queue)
                    sock.sendto(packet, destination)
                timeout = max(0, min(0.005, queue[0][0] - now)) if queue else 0.005
                for sock in select(sockets, [], [], timeout)[0]:
                    try:
                        packet, source = sock.recvfrom(65535)
                    except ConnectionResetError:
                        # No Windows, um processo que fechou pode gerar um ICMP neste socket UDP.
                        continue
                    if source == target:
                        destination, direction = addresses[sock], "down"
                    else:
                        addresses[sock] = source
                        destination, direction = target, "up"
                    totals[(direction, "bytes")] += len(packet)
                    totals[(direction, "packets")] += 1
                    rng = random[sock, direction]
                    if direction == "down" and sock.getsockname()[1] in (blocked_downlinks or ()):
                        totals[(direction, "shutdown dropped")] += 1
                    elif blackout.is_set() or (degraded and rng.random() < 0.12):
                        totals[(direction, "dropped")] += 1
                    elif degraded:
                        serial += 1
                        heappush(queue, (monotonic() + rng.uniform(0.045, 0.075), serial, sock, destination, packet))
                    else:
                        sock.sendto(packet, destination)

        worker = Thread(target=forward, daemon=True)
        worker.start()
        try:
            yield [sock.getsockname()[1] for sock in sockets], totals, blackout
        finally:
            stop.set()
            worker.join(timeout=2)


def command(peers, action, **data):
    for peer in peers:
        peer.command(action, **data)
    for peer in peers:
        peer.command_done()


def pose(karts, x, y, spacing):
    return {str(peer): [x, y + i * spacing, pi / 2, 0, 0] for i, peer in enumerate(karts)}


def measure_latency(host, client, samples):
    peers = (host, client)
    ids = [peer.state["race"]["local"] for peer in peers]
    poses = pose(ids, -288, 1200, -120)
    results = {peer.label: [] for peer in peers}
    for i in range(samples):
        for peer in peers:
            drive(peer)
        observe(host, lambda state: all(state["karts"][number]["throttle"] == 0 for number in ids),
                "soltura dos aceleradores no host")
        command([host], "reset", poses=poses)
        for peer, number in zip(peers, ids):
            try:
                observe(peer, lambda state: speed(state["karts"][number]) < 0.05
                        and dist(state["karts"][number]["position"], poses[number][:2]) < 0.05
                        and abs(state["camera_x"] - poses[number][0]) < 0.05, "repouso e câmera centralizada")
            except AssertionError as error:
                race = peer.state["race"]
                kart = race["karts"][number]
                raise AssertionError(f"Tentativa {i + 1}, {peer.label}: posição {kart['position']}, "
                                     f"câmera {race['camera_x']}, velocidade {kart['velocity']}") from error
        # Varia a fase de injeção em relação ao passo de rede sem alterar a carga.
        sleep(((i * 13) % 21) / 1000)
        command(peers, "pulse")
        for peer in peers:
            state = observe(peer, lambda race: race["motion_ms"] > 0 and race["camera_ms"] > 0, "reação do kart e da câmera")
            results[peer.label].append([state["motion_ms"], state["camera_ms"]])
    for peer in peers:
        drive(peer)
    return results


def cpu_seconds(process):
    times = process.cpu_times()
    return times.user + times.system


def steady_run(host, clients, totals, segments, seconds, degraded):
    peers = (host, *clients)
    ids = [peer.state["race"]["local"] for peer in peers]
    poses = pose(ids, -950, 1000, 54)
    monitored = [host, clients[0]]
    processes = [psutil.Process(peer.process.pid) for peer in peers]
    results = []
    for _ in range(segments):
        for peer in peers:
            drive(peer)
        if degraded:
            sleep(0.18)
        command([host], "reset", poses=poses)
        for peer in peers:
            drive(peer, "accelerate")
        host.send("watch_race", value=True)
        active = observe(host, lambda state: all(kart["throttle"] == 1 for kart in state["karts"].values()), "todos acelerando")
        host.send("watch_race", value=False)
        command(monitored, "trace_start")
        initial = totals.copy()
        initial_cpu = [cpu_seconds(process) for process in processes]
        started = monotonic()
        sleep(seconds)
        elapsed = monotonic() - started
        network = {" ".join(key): value for key, value in (totals - initial).items()}
        cpu = [(cpu_seconds(process) - before) / elapsed * 100 for process, before in zip(processes, initial_cpu)]
        command(monitored, "trace_stop")
        host.send("watch_race", value=True)
        final = host.state["race"]
        assert final["active"] and len(final["karts"]) == len(peers) and host.state["phase"] == RACING
        for number in ids:
            assert final["karts"][number]["position"][0] - active["karts"][number]["position"][0] > 30, number
            if number != "1":
                assert final["karts"][number]["sequence"] - active["karts"][number]["sequence"] > elapsed * 10
        results.append({"seconds": elapsed, "network": network, "cpu": cpu,
                        "host": host.trace(), "client": clients[0].trace()})
    return results


def stability(host, clients, blackout, profile, degraded):
    client = clients[0]
    client_id = client.state["race"]["local"]
    if degraded:
        started = monotonic()
        blackout.set()
        try:
            observe(host, lambda race: all(race["karts"][peer.state["race"]["local"]]["throttle"] == 0
                                          for peer in clients), "neutralização durante perda total", timeout=2)
            neutral = (monotonic() - started) * 1000
            sleep(max(0, 0.45 - (monotonic() - started)))
        finally:
            blackout.clear()
        start = monotonic()
        observe(host, lambda race: all(race["karts"][peer.state["race"]["local"]]["throttle"] == 1
                                      for peer in clients), "retomada sem reconectar", timeout=3)
        recovery = {"neutral_ms": neutral, "resume_ms": (monotonic() - start) * 1000}
    else:
        recovery = {}
    if not degraded:
        client.send("silence_inputs", value=True)
        idle = observe(host, lambda state: state["karts"][client_id]["throttle"] == 0, "expiração dos controles")
        seq = idle["karts"][client_id]["sequence"]
        client.send("raw_inputs", messages=[(seq + i, 0, 1, 0) for i in range(1, 49)])
        valid = observe(host, lambda state: state["karts"][client_id]["sequence"] > seq, "rajada parcialmente aceita")
        assert valid["karts"][client_id]["sequence"] <= seq + profile.settings()["input_burst"] + 5
        sleep(0.1)
        assert host.read()["race"]["karts"][client_id]["sequence"] < seq + 48
    client.send("race_leave")
    assert_offline(client)
    host.await_state(lambda state: state["phase"] == RACING and client_id not in state["snapshot"]["players"], "saída sem interromper o host")
    for survivor in clients[1:]:
        survivor.await_state(lambda state: state["phase"] == RACING and client_id not in state["race"]["karts"], "remoção do kart")
    started = monotonic()
    host.send("race_leave")
    for survivor in clients[1:]:
        assert_offline(survivor, timeout=65)
        survivor.await_state(lambda state: state["scene"] == MENU, "retorno ao menu LAN")
    if len(clients) > 1:
        recovery["host_shutdown_ms"] = (monotonic() - started) * 1000
    return recovery


@contextmanager
def race_session(godot, profile, graphical, client_count, degraded, seed, blocked_downlinks=None):
    with room(godot, profile, graphical) as spawn:
        host = spawn("host")
        clients = [spawn(f"client{i}") for i in range(1, client_count + 1)]
        port = open_room(host, scene_timeout=16, admission_timeout=10)
        with relay(port, client_count, degraded, seed, blocked_downlinks) as (ports, totals, blackout):
            for i, (client, proxy_port) in enumerate(zip(clients, ports), 1):
                client.send("join", name=f"Jogador {i}", port=proxy_port, admission_timeout=10)
                roster(host, clients[:i])
            ready_all(host, clients)
            for peer in (host, *clients):
                peer.send("watch_race")
            begin(host, clients)
            for peer in (host, *clients):
                peer.send("watch_race", value=False)
            yield host, clients, ports, totals, blackout


def run_case(godot, profile, case, samples, segments, seconds, seed):
    graphical = case == "grafico"
    degraded = case in ("degradado", "seis-degradado")
    client_count = 5 if case.startswith("seis") else 1
    with race_session(godot, profile, graphical, client_count, degraded, seed) as session:
        host, clients, _, totals, blackout = session
        command([clients[0]], "watch")
        settings = profile.settings()
        expected_rates = [settings[key] for key in ("input_hz", "snapshot_hz", "local_buffer_ms", "remote_buffer_ms",
                                                    "input_messages_per_second", "input_burst", "input_expiry_ms")]
        for peer in (host, *clients):
            assert peer.read()["race"]["rates"] == expected_rates
        result = {"profile": profile.settings(), "case": case}
        if client_count == 1:
            for peer in (host, *clients):
                peer.send("watch_race")
            result["latency"] = measure_latency(host, clients[0], samples)
            for peer in (host, *clients):
                peer.send("watch_race", value=False)
        result["segments"] = steady_run(host, clients, totals, segments, seconds, degraded)
        result["stability"] = stability(host, clients, blackout, profile, degraded)
        return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--profile", nargs="+", choices=[*PROFILES, "camera", "buffer-zero"], default=list(PROFILES))
    parser.add_argument("--case", nargs="+", choices=["grafico", "headless", "degradado", "seis", "seis-degradado"],
                        default=["grafico", "headless", "degradado", "seis", "seis-degradado"])
    parser.add_argument("--samples", type=int, default=36)
    parser.add_argument("--segments", type=int, default=5)
    parser.add_argument("--seconds", type=float, default=1.8)
    parser.add_argument("--seed", type=int, default=5202)
    parser.add_argument("--resume", action="store_true", help="preserva arquivos de casos já concluídos nesta pasta")
    args = parser.parse_args()
    profiles = {**PROFILES, "camera": replace(PROFILES["atual"], smooth_client_camera=True),
                "buffer-zero": replace(PROFILES["atual"], local_buffer_ms=0)}
    args.output.mkdir(parents=True, exist_ok=True)
    failures = False
    for i, case in enumerate(args.case):
        # Alterna quem executa primeiro para distribuir a influência da ordem de execução.
        order = args.profile[i % len(args.profile):] + args.profile[:i % len(args.profile)]
        for profile in order:
            if profile in ("camera", "buffer-zero") and case != "grafico":
                continue
            target = args.output / f"{profile}-{case}.json"
            if args.resume and target.is_file():
                continue
            print(f"{profile} / {case}", flush=True)
            try:
                result = run_case(args.godot, profiles[profile], case, args.samples, args.segments, args.seconds, args.seed)
                target.write_text(json.dumps(result), encoding="utf-8")
                print("  OK", flush=True)
            except (AssertionError, OSError):
                print_exc()
                failures = True
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
