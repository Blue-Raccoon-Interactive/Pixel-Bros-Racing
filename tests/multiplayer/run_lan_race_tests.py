"""Valida física LAN, apresentação e rede em processos Godot locais."""

import argparse
from os import environ
from contextlib import contextmanager
from heapq import heappop, heappush
from math import dist, hypot, pi
from random import Random
from select import select
import socket
from statistics import median
from threading import Event, Thread
from time import monotonic, sleep

from run_lobby_tests import (
    LOADING, MENU, RACING, add_transport_option, is_online, assert_offline, assert_racing, cluster, open_room, ready_all, roster,
)


GRID = [(-288, 1200), (-288, 1080), (-388, 1200), (-388, 1080), (-488, 1080), (-488, 1200)]


def observe(peer, predicate, description, timeout=12):
    return peer.await_state(lambda state: "race" in state and predicate(state["race"]), description, timeout)["race"]


def kart(peer, number):
    return peer.read()["race"]["karts"][number]


def speed(state):
    return hypot(*state["velocity"])


def drive(peer, *actions, measure=False):
    peer.send("drive", pressed=actions, measure=measure)


def join(host, clients, target):
    for index, client in enumerate(clients, 1):
        client.send("join", name=f"Jogador {index}", port=target)
        roster(host, clients[:index])
        initial_kart = client.state["local"]["kart_id"]
        client.send("kart", index=index)
        client.await_state(lambda state: state["local"]["kart_id"] != initial_kart, "seleção de kart confirmada")
    ready_all(host, clients)
    for peer in (host, *clients):
        peer.send("watch_race")


def verify_grid(host, clients, snapshot):
    participants = snapshot["players"]
    for peer in (host, *clients):
        race = observe(peer, lambda state: state["active"], "grade liberada")
        assert race["track"].endswith("/" + snapshot["track_id"] + ".tscn")
        assert race["karts"].keys() == participants.keys()
        assert race["revision"] == snapshot["revision"]
        for number, state in race["karts"].items():
            player = participants[number]
            assert dist(state["position"], GRID[player["slot"]]) < 0.1, state
            assert abs(state["rotation"] - pi / 2) < 0.001
            assert state["node"] == f"Kart_{number}" and state["id"] == player["kart_id"]
            assert state["sprite"] and state["engine"] and not state["controller"]
            assert state["camera"] == (number == race["local"])
            assert state["physics"] == (peer == host)
            if peer != host:
                assert state["layer"] == state["mask"] == state["shapes"] == 0


def begin(host, clients):
    host.send("start")
    snapshot = assert_racing(host, clients)
    verify_grid(host, clients, snapshot)
    return snapshot


def test_controls_and_collisions(host, client):
    number = client.state["race"]["local"]
    drive(client, "accelerate")
    accelerated = observe(host, lambda state: speed(state["karts"][number]) > 100, "aceleração no host")
    assert dist(accelerated["karts"]["1"]["position"], GRID[0]) < 0.1
    observed = observe(client, lambda state: speed(state["karts"][number]) > 65, "aceleração na réplica")
    assert observed["karts"][number]["throttle"] == 1.0
    drive(client, "brake")
    observe(host, lambda state: state["karts"][number]["throttle"] == -1
            and abs(state["karts"][number]["velocity"][0]) < 55, "frenagem")
    drive(client, "accelerate", "steer_right")
    observe(host, lambda state: state["karts"][number]["steer"] == 1
            and state["karts"][number]["rotation"] > pi / 2 + 0.2, "direção no host")
    observe(client, lambda state: state["karts"][number]["rotation"] > pi / 2 + 0.15, "rotação recebida")
    drive(client)
    settled = observe(host, lambda state: speed(state["karts"][number]) < 0.05, "kart em repouso")["karts"][number]
    replica = observe(client, lambda state: speed(state["karts"][number]) < 0.05, "réplica em repouso")["karts"][number]
    assert dist(settled["position"], replica["position"]) < 0.15
    assert abs(settled["rotation"] - replica["rotation"]) < 0.001
    assert 1 <= replica["samples"] <= 32

    host.send("arrange_karts", poses={"1": [-220, 1140, pi / 2, 290, 0], number: [-120, 1140, pi / 2, 0, 0]})
    observe(host, lambda state: state["karts"]["1"]["contacts"].get(f"Kart_{number}")
            and state["karts"][number]["position"][0] > -119.9, "colisão entre karts e deslocamento do atingido")
    host.send("arrange_karts", poses={number: [-220, 1140, pi / 2, 290, 0], "1": [-120, 1140, pi / 2, 0, 0]})
    reverse_contact = observe(host, lambda state: state["karts"][number]["contacts"].get("Kart_1"), "colisão na ordem inversa")
    reverse_impulse = reverse_contact["karts"]["1"]["impulse"]
    print(f"  Impulso do kart atingido no primeiro contato inverso: {reverse_impulse:.2f} px/s")
    host.send("arrange_karts", poses={"1": [-350, 1250, pi, 0, 280], number: [-120, 1080, pi / 2, 0, 0]})
    wall = observe(host, lambda state: state["karts"]["1"]["contacts"].get("wall"), "colisão com a barreira da pista")
    assert wall["karts"]["1"]["position"][1] < 1325
    assert speed(wall["karts"]["1"]) < 220
    observe(client, lambda state: state["karts"]["1"]["position"][1] >= 1260, "posição após colisão recebida")
    assert not kart(client, "1")["contacts"] and not kart(client, number)["contacts"]


def test_inputs(host, client):
    number = client.state["race"]["local"]
    client.send("silence_inputs", value=True)
    sleep(0.32)
    host.send("watch_race")
    start = kart(host, number)["sequence"]
    for messages in (
        [(start + 1, 0, 1, 1), ("invalid", 0, 1, 0), (start + 2, "nan", 1, 0), (start + 3, 0, "1", 0)],
        [(start + 4, 1.01, 1, 0), (start + 5, 0, -2, 0), (start, 0, 1, 0), (0x80000000, 0, 1, 0)],
    ):
        client.send("raw_inputs", messages=messages)
        sleep(0.15)
        assert kart(host, number)["sequence"] == start and kart(host, number)["throttle"] == 0.0
    client.send("raw_inputs", messages=[(start + 6, 0, 1, 0)])
    observe(host, lambda state: state["karts"][number]["sequence"] == start + 6
            and state["karts"][number]["throttle"] == 1, "input válido recebido")
    client.send("raw_inputs", messages=[(start + 6, 0, -1, 0), (start + 5, 0, -1, 0)])
    expired = observe(host, lambda state: state["karts"][number]["throttle"] == 0, "expiração em 250 ms")
    assert expired["karts"][number]["sequence"] == start + 6
    assert not any(state.get("race", {}).get("karts", {}).get(number, {}).get("throttle") == -1
                   for state in host.history[-8:])
    last_valid = start + 6
    # A rajada padrão é de 12, com margem para recarga entre entregas do mesmo lote.
    burst_ceiling = last_valid + 12 + 4
    client.send("raw_inputs", messages=[(last_valid + i, 0, 1, 0) for i in range(1, 51)])
    observe(host, lambda state: state["karts"][number]["sequence"] > last_valid, "limitação por remetente")
    sleep(0.3)
    host.send("watch_race")
    assert last_valid < kart(host, number)["sequence"] <= burst_ceiling
    assert kart(host, "1")["throttle"] == 0
    client.send("silence_inputs", value=False)


def test_snapshot_rejection(host, client, number):
    host.send("hold_snapshot")
    for kind in ("invalid", "unknown_peer", "old_time"):
        before = observe(client, lambda state: state["snapshot_time"] > 0, "snapshot recebido")["snapshot_time"]
        host.send("raw_snapshot", kind=kind, peer=number)
        observe(client, lambda state: before < state["snapshot_time"] < (1 << 50), "snapshot válido após descarte")


def test_six(godot):
    with cluster(godot) as spawn:
        host = spawn("host")
        clients = [spawn(f"client{i}") for i in range(1, 6)]
        port = open_room(host)
        join(host, clients, port)
        clients[-1].send("delay_phase", phase=LOADING)
        host.send("start")
        loaded = observe(host, lambda state: bool(state["karts"]) and not state["active"], "espera pelo último ACK")
        assert host.state["phase"] == LOADING
        drive(host, "accelerate")
        sleep(0.30)
        blocked = host.read()["race"]
        assert host.state["phase"] == LOADING and not blocked["active"]
        assert blocked["karts"]["1"]["position"] == loaded["karts"]["1"]["position"]
        assert all(not state["physics"] for state in blocked["karts"].values())
        drive(host)
        match = assert_racing(host, clients)
        verify_grid(host, clients, match)

        for client in clients:
            number = client.state["race"]["local"]
            drive(client, "accelerate")
            moving = observe(host, lambda state: state["karts"][number]["throttle"] == 1, f"controle de {client.label}")
            assert all(state["throttle"] == 0 for key, state in moving["karts"].items() if key != number)
            drive(client)
            observe(host, lambda state: state["karts"][number]["throttle"] == 0, f"soltura de {client.label}")
        for peer in (host, *clients):
            drive(peer, "accelerate")
        observe(host, lambda state: all(kart["throttle"] == 1 for kart in state["karts"].values()),
                "seis karts com comandos simultâneos")
        for peer in (host, *clients):
            drive(peer)
        departing = clients.pop()
        gone_id = departing.state["race"]["local"]
        survivor = clients[0]
        survivor_id = survivor.state["race"]["local"]
        test_snapshot_rejection(host, survivor, survivor_id)
        drive(survivor, "accelerate")
        host.send("hold_snapshot")
        departing.send("race_leave")
        assert_offline(departing)
        departing.await_state(lambda state: state["scene"] == MENU, "retorno pela confirmação de saída")
        remaining = roster(host, clients)
        assert remaining["phase"] == RACING and remaining["start_id"] == match["start_id"]
        assert remaining["players"] == {key: value for key, value in match["players"].items() if key != gone_id}
        host.send("raw_snapshot", kind="old_roster", peer=survivor_id)
        for peer in (host, *clients):
            active = observe(peer, lambda state: state["active"] and state["karts"].keys() == remaining["players"].keys()
                             and state["karts"][survivor_id]["throttle"] == 1, "corrida após a saída")
            assert active["revision"] == remaining["revision"] and active["snapshot_time"] < (1 << 50)
        drive(survivor)
        while len(clients) > 1:
            leaving = clients.pop()
            leaving_id = leaving.state["race"]["local"]
            if len(clients) == 3:
                leaving.process.kill()
                leaving.process.wait(timeout=5)
                host.await_state(lambda state: leaving_id not in state["snapshot"]["players"],
                                 "remoção do cliente encerrado abruptamente", timeout=65)
            else:
                leaving.send("race_leave")
                assert_offline(leaving)
            remaining = roster(host, clients)
            assert remaining["phase"] == RACING and remaining["start_id"] == match["start_id"]
            for peer in (host, *clients):
                observe(peer, lambda state: state["active"] and state["karts"].keys() == remaining["players"].keys(),
                        f"corrida com {len(clients) + 1} karts restantes")
        drive(survivor, "brake")
        observe(host, lambda state: state["karts"][survivor_id]["throttle"] == -1, "controle dos sobreviventes")
        host.send("race_leave")
        for peer in (host, *clients):
            assert_offline(peer)
            peer.await_state(lambda state: state["scene"] == MENU, "retorno após encerramento do host")
        port = open_room(host)
        join(host, [departing], port)
        restarted = begin(host, [departing])
        assert restarted["room_id"] != match["room_id"] and restarted["start_id"] != match["start_id"]
    print("OK - dois a seis karts, barreira, controles simultâneos, saídas, perda de cliente, snapshots antigos e reutilização")


def measure_latency(host, client, samples, settling=0.26):
    number = client.state["race"]["local"]
    for peer in (host, client):
        measurements = []
        for _ in range(samples):
            host.send("arrange_karts", poses={"1": [-288, 1200, pi / 2, 0, 0], number: [-288, 1080, pi / 2, 0, 0]})
            sleep(settling)
            local = peer.state["race"]["local"]
            observe(peer, lambda state: speed(state["karts"][local]) < 0.05
                    and dist(state["karts"][local]["position"], GRID[int(peer is client)]) < 0.05, "repouso antes da medição")
            drive(peer, "accelerate", measure=True)
            measured = observe(peer, lambda state: state["motion_ms"] >= 0, "resposta visual")
            measurements.append(measured["motion_ms"])
            drive(peer)
            observe(host, lambda state: state["karts"][local]["throttle"] == 0, "liberação do acelerador")
        assert all(0 < value < 850 for value in measurements), measurements
        print(f"  {peer.label}: n={samples}, mediana={median(measurements):.1f} ms, "
              f"mín./máx.={min(measurements):.1f}/{max(measurements):.1f} ms")


def test_local_impact(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host"), spawn("client")
        join(host, [client], open_room(host))
        begin(host, [client])
        number = client.state["race"]["local"]
        drive(host, "accelerate")
        host.send("arrange_karts", poses={"1": [-350, 1250, pi, 0, 280]})
        for peer in (host, client):
            observe(peer, lambda r: r["karts"]["1"]["impact"] == 1, "impacto na parede")
        sleep(0.9)
        assert kart(host, "1")["shake_started"]
        assert kart(host, "1")["impact"] == 1 and kart(host, "1")["offset"] == 0
        assert not kart(client, "1")["shake_started"] and not kart(client, number)["shake_started"]
        host.send("arrange_karts", poses={number: [-500, 1250, pi, 0, 280]})
        observe(client, lambda r: r["karts"][number]["shake_started"], "tremor do cliente")
        assert not kart(host, number)["shake_started"]
    print("OK - contato contínuo e tremor restrito ao piloto local")


def test_pair(godot, graphical=False):
    with cluster(godot, graphical=graphical) as spawn:
        host, client = spawn("host"), spawn("client")
        join(host, [client], open_room(host))
        begin(host, [client])
        if graphical:
            for peer in (host, client):
                peer.send("frame_probe")
                frame = observe(peer, lambda state: bool(state["frame"].get("size")), "frame renderizado")
                assert frame["display"] != "headless" and min(frame["frame"]["size"]) > 200 and frame["frame"]["varied"]
        test_controls_and_collisions(host, client)
        measure_latency(host, client, samples=7)
        if not graphical:
            test_inputs(host, client)
            started = monotonic()
            host.process.kill()
            host.process.wait(timeout=5)
            assert_offline(client, "ending", "Conexão com o host encerrada", timeout=65)
            client.await_state(lambda state: state["scene"] == MENU, "retorno após perda abrupta do host")
            print(f"  Perda abrupta do host ({'WebRTC' if is_online() else 'ENet'}): {monotonic() - started:.1f} s")
    print("OK - duas instâncias, física, apresentação e responsividade")


@contextmanager
def impaired_link(target_port, *, delay=(0.045, 0.075), loss=0.12, enabled=None):
    """Proxy UDP de loopback nas duas direções, com jitter e perdas determinísticos."""
    target = ("127.0.0.1", target_port)
    stop = Event()
    counts = {"sent": 0, "dropped": 0, "sent_bytes": 0, "dropped_bytes": 0}
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))

        def relay():
            rng = Random(52)
            queue = []
            client = None
            while not stop.is_set():
                now = monotonic()
                while queue and queue[0][0] <= now:
                    _, destination, packet = heappop(queue)
                    sock.sendto(packet, destination)
                    counts["sent"] += 1
                    counts["sent_bytes"] += len(packet)
                wait = max(0, min(0.02, queue[0][0] - now)) if queue else 0.02
                if not select([sock], [], [], wait)[0]:
                    continue
                try:
                    packet, source = sock.recvfrom(65535)
                except ConnectionResetError:
                    # No Windows, o UDP notifica que um destino fechou a porta.
                    continue
                if source != target:
                    client = source
                destination = client if source == target else target
                if destination is None:
                    continue
                if enabled is not None and not enabled.is_set():
                    sock.sendto(packet, destination)
                elif rng.random() < loss:
                    counts["dropped"] += 1
                    counts["dropped_bytes"] += len(packet)
                else:
                    heappush(queue, (monotonic() + rng.uniform(*delay), destination, packet))

        worker = Thread(target=relay, daemon=True)
        worker.start()
        try:
            yield sock.getsockname()[1], counts
        finally:
            stop.set()
            worker.join(timeout=2)


def test_impaired(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host"), spawn("client")
        port = open_room(host, scene_timeout=12)
        with impaired_link(port) as (proxy_port, counts):
            join(host, [client], proxy_port)
            begin(host, [client])
            test_controls_and_collisions(host, client)
            measure_latency(host, client, samples=7, settling=0.6)
            assert counts["dropped"] > 10 and counts["sent"] > 100, counts
            print(f"  Proxy UDP: {counts['sent']} datagramas entregues, {counts['dropped']} descartados")
    print("OK - atraso de 45–75 ms por sentido e 12% de perda configurada em loopback")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    parser.add_argument("--suite", choices=("headless", "graphical", "impaired", "all"), default="all")
    add_transport_option(parser)
    args = parser.parse_args()
    environ["PBR_TEST_TRANSPORT"] = args.transport
    if args.suite in ("headless", "all"):
        print("HEADLESS", flush=True)
        test_six(args.godot)
        test_local_impact(args.godot)
        test_pair(args.godot)
    if args.suite in ("graphical", "all"):
        print("GRÁFICO", flush=True)
        test_pair(args.godot, graphical=True)
    if args.suite in ("impaired", "all"):
        if not is_online():
            print("REDE SIMULADA", flush=True)
            test_impaired(args.godot)
        elif args.suite == "impaired":
            parser.error("O proxy de datagramas UDP pertence à suíte ENet.")


if __name__ == "__main__":
    main()
