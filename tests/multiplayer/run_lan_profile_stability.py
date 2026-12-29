"""Valida a sessão prolongada, o buffer local e o retorno ao menu do perfil A."""

import argparse
from dataclasses import replace
import json
from math import dist
from pathlib import Path
from statistics import median, quantiles
from time import monotonic, sleep

from run_lan_profile_benchmark import PROFILES, command, race_session, steady_run
from run_lobby_tests import LAN_RACE, MENU, RACING, wait_for


EXPECTED_RATES = [60, 30, 33, 100, 90, 12, 250]
CLIENT_COUNT = 5


def check_occupancy(host, clients, race_id, participant_ids):
    result = {}
    for peer in [host, *clients]:
        state = peer.read()
        assert peer.process.poll() is None, peer.label
        assert state["scene"] == LAN_RACE and state["phase"] == RACING and state["race"]["active"], peer.label
        assert (state["snapshot"]["room_id"], state["snapshot"]["start_id"]) == race_id, peer.label
        assert set(state["race"]["karts"]) == participant_ids, peer.label
        if peer is not host:
            buffers = state["race"]["buffers"]
            assert set(buffers) == participant_ids, peer.label
            for kart, (current, maximum) in buffers.items():
                # A 30 Hz, 12 amostras (cerca de 400 ms) já superam a janela remota.
                assert 0 < current <= maximum <= 12, (peer.label, kart, current, maximum)
            result[peer.label] = buffers
    return result


def describe(values):
    return {
        "median": median(values),
        "p95": quantiles(values, n=20, method="inclusive")[18] if len(values) > 1 else values[0],
        "max": max(values),
    }


def evaluate_hold(segments):
    advancing_speed = still = exhausted = held_at_latest = 0
    episodes, arrival_ms = [], []
    for segment in segments:
        local = segment["client"]["karts"]["local"]
        arrival_ms.extend(snapshot[1] / 1000 for snapshot in local["received"])
        duration = 0
        for previous, frame in zip(local["frames"], local["frames"][1:]):
            if frame[3] >= 50:
                advancing_speed += 1
                exhausted += frame[4]
                if dist(previous[1:3], frame[1:3]) < 0.01:
                    still += 1
                    held_at_latest += frame[4] and frame[5]
                    duration += frame[0] - previous[0]
                    continue
            if duration:
                episodes.append(duration / 1000)
                duration = 0
        if duration:
            episodes.append(duration / 1000)
    return {
        "windows": len(segments), "eligible_frames": advancing_speed, "still_frames": still,
        "exhausted_frames": exhausted, "held_at_latest": held_at_latest, "episodes": len(episodes),
        "episode_ms": describe(episodes) if episodes else {}, "arrival_ms": describe(arrival_ms),
        "arrivals": len(arrival_ms),
    }


def shutdown(host, clients, totals, block=None, port=None):
    started = monotonic()
    returned = {}
    if block is not None:
        block.add(port)
    try:
        host.send("race_leave")

        def collect():
            if block is not None and monotonic() - started >= 0.45:
                block.clear()
            for peer in [host, *clients]:
                state = peer.read()
                assert peer.process.poll() is None, peer.label
                if state["scene"] == MENU and peer.label not in returned:
                    assert state["phase"] == state["network"] == 0
                    assert not any(state[key] for key in ["snapshot", "local", "endpoints"])
                    returned[peer.label] = {"total_ms": (monotonic() - started) * 1000}
            return len(returned) == len(clients) + 1

        wait_for(collect, "volta de todos ao menu", timeout=65)
    finally:
        if block is not None:
            block.clear()
    for peer in [host, *clients]:
        log = peer.log.read_text(encoding="utf-8")
        cleanup = [line.split()[-1] for line in log.splitlines() if line.startswith("LAN_PROFILE_CLEANUP ")]
        transition = [float(line.split()[-1]) for line in log.splitlines() if line.startswith("LAN_PROFILE_MENU_MS ")]
        assert cleanup == ["[0,0,0]"] and len(transition) == 1, (peer.label, cleanup, transition)
        returned[peer.label]["scene_ms"] = transition[0]
    dropped = totals["down", "shutdown dropped"]
    if block is not None:
        assert dropped > 0, "Nenhum datagrama de saída foi descartado no enlace selecionado"
        fastest_unblocked = min(returned[peer.label]["total_ms"] for peer in clients[1:])
        assert returned[clients[0].label]["total_ms"] > fastest_unblocked + 1000
    return {"participants": returned, "downlink_dropped_on_close": dropped}


def check_default(godot, duration, windows, seed):
    block = set()
    with race_session(godot, None, False, CLIENT_COUNT, True, seed, block) as session:
        host, clients, ports, totals, _ = session
        for peer in [host, *clients]:
            assert peer.read()["race"]["rates"] == EXPECTED_RATES, peer.label
        command(clients, "watch", all_buffers=True)
        race_id = (host.state["snapshot"]["room_id"], host.state["snapshot"]["start_id"])
        participant_ids = set(host.state["race"]["karts"])
        segments, occupancy = [], []
        started = monotonic()
        histories = {peer: len(peer.history) for peer in [host, *clients]}
        while len(segments) < windows or monotonic() - started < duration:
            # Distribui as janelas de movimento dentro de uma única corrida.
            target = started + len(segments) * duration / windows
            sleep(max(0, target - monotonic()))
            segments.extend(steady_run(host, clients, totals, 1, 1.8, True))
            buffers = check_occupancy(host, clients, race_id, participant_ids)
            elapsed = monotonic() - started
            occupancy.append({"seconds": elapsed, "clients": buffers})
            if len(segments) == 1 or len(segments) % 3 == 0:
                print(f"  {elapsed:.1f} s, {len(segments)} janelas, cinco clientes conectados", flush=True)
        for peer, index in histories.items():
            assert all(state["scene"] == LAN_RACE and state["phase"] == RACING for state in peer.history[index:]), peer.label
        return {
            "duration_s": elapsed, "occupancy": occupancy, "local": evaluate_hold(segments[:windows]),
            "movement_windows": len(segments),
            "shutdown": shutdown(host, clients, totals, block=block, port=ports[0]),
        }


def check_buffer_control(godot, windows, seed):
    profile = replace(PROFILES["A"], local_buffer_ms=50)
    with race_session(godot, profile, False, CLIENT_COUNT, True, seed) as session:
        host, clients, _, totals, _ = session
        command([clients[0]], "watch")
        segments = steady_run(host, clients, totals, windows, 1.8, True)
        return {"local": evaluate_hold(segments), "shutdown": shutdown(host, clients, totals)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--duration", type=float, default=300, help="Duração mínima em segundos na mesma corrida")
    parser.add_argument("--windows", type=int, default=24)
    parser.add_argument("--seed", type=int, default=5241)
    args = parser.parse_args()
    if args.duration <= 0 or args.windows <= 0:
        parser.error("duração e quantidade de janelas devem ser positivas")
    args.output.mkdir(parents=True, exist_ok=True)
    print("Perfil A da cena com seis instâncias, atraso e perda", flush=True)
    result = check_default(args.godot, args.duration, args.windows, args.seed)
    (args.output / "perfil-a.json").write_text(json.dumps(result), encoding="utf-8")
    print("Controle com apenas o buffer local em 50 ms", flush=True)
    result = check_buffer_control(args.godot, args.windows, args.seed)
    (args.output / "controle-50ms.json").write_text(json.dumps(result), encoding="utf-8")
    print("OK - sessão, ocupação, interpolação e retorno ao menu", flush=True)


if __name__ == "__main__":
    main()
