"""Integration tests for authoritative LAN race rules, HUD, loading and AI.

Uses real Godot/ENet peers and actual checkpoint Area2D body-entered events.
Teleport commands exist only in the test driver to make checkpoint traversal
deterministic; this is not a manual playthrough or an AI driving quality test.
"""
import argparse
from os import environ
from time import sleep

from run_lobby_tests import (
    LOADING, RACING, MENU, MAIN, SINGLE_PLAYER, SINGLE_RACE, cluster, open_room, ready_all, roster, converge,
    assert_racing, assert_offline, add_transport_option,
)


def observe(peer, predicate, description, timeout=12):
    return peer.await_state(
        lambda s: bool(s.get("race", {}).get("rules"))
        and predicate(s["race"]), description, timeout
    )["race"]


def sync_rules(host, clients, predicate, description):
    authority = observe(host, lambda r: predicate(r["rules"]["state"]), description)
    expected = authority["rules"]["state"]
    for client in clients:
        mirror = observe(client, lambda r: r["rules"]["state"] == expected, description)
        assert mirror["rules"]["mirror"]
        assert mirror["rules"]["hud_rank"] == f'{mirror["rules"]["rank"]}º'
    return expected


def checkpoint(host, racer, index):
    host.send("checkpoint", peer=racer, index=index)
    observe(host, lambda r: r["rules"]["checkpoint_done"] == host.sequence, "checkpoint processado")


def lap_sequence(host, clients, racer, loops, expected):
    count = host.read()["race"]["rules"]["checkpoints"]
    for lap in range(loops):
        for index in range(1, count):
            checkpoint(host, racer, index)
        checkpoint(host, racer, 0)
        progress = 1 + (lap + 1) * count
        sync_rules(host, clients,
                   lambda s: s["progress"][str(racer)] == progress,
                   f"piloto {racer} completou volta {lap+1}")
    if expected:
        assert host.read()["race"]["rules"]["state"]["finished"] == expected


def create_match(host, clients, fill=False, late=None):
    port = open_room(host)
    assert not host.state["snapshot"]["fill_with_ai"]
    for i, client in enumerate(clients):
        client.send("join", port=port, name=f"Piloto {i+1}")
        roster(host, clients[:i+1])
    if fill:
        verify_lobby_ai(host, clients, port, late)
    ready_all(host, clients)
    for peer in [host, *clients]:
        peer.send("watch_race")
    clients[-1].send("delay_phase", phase=LOADING)
    if fill:
        clients[-1].send("delay_grid_ack")
    host.send("start")
    waiting = observe(host, lambda r: r["rules"]["countdown"] == "AGUARDANDO...",
                      "barreira inicial")
    assert not waiting["active"] and host.state["phase"] == LOADING
    assert all(not k["physics"] for k in waiting["karts"].values())
    host.send("drive", pressed=["accelerate"])
    sleep(.2)
    assert not host.read()["race"]["active"]
    host.send("drive", pressed=[])
    if fill:
        waiting_grid = observe(host, lambda r: host.state["phase"] == RACING
                               and r["rules"]["countdown"] == "AGUARDANDO..."
                               and len(r["karts"]) == 6, "barreira de grade IA")
        assert waiting_grid["rules"]["grid_acks"] == 0 and not waiting_grid["active"]
    assert_racing(host, clients)
    for peer in [host, *clients]:
        for step in ("3", "2", "1", "VAI!"):
            peer.await_state(
                lambda _s: any(x.get("race", {}).get("rules", {}).get("countdown") == step
                               for x in peer.history), f"passo {step}")
        for step in ("3", "2", "1"):
            frames = [x["race"] for x in peer.history
                      if x.get("race", {}).get("rules", {}).get("countdown") == step]
            assert frames and all(not r["active"] and
                                  all(not k["physics"] for k in r["karts"].values()) for r in frames)
        race = observe(peer, lambda r: r["active"], "largada")
        assert race["rules"]["total_laps"] == 3
        assert race["rules"]["checkpoint_monitoring"] == (peer is host)
        assert all(k["physics"] == (peer is host) for k in race["karts"].values())
        assert len(race["karts"]) == (6 if fill else len(clients) + 1)


def verify_lobby_ai(host, clients, port, late):
    for peer in [host, *clients]:
        peer.send("show_lobby_ui")
        ui = peer.await_state(lambda s: "lobby_ai_ui" in s, "lobby real")["lobby_ai_ui"]
        assert ui["host_control"] == (peer is host)
        assert ui["text"] == "PREENCHER COM IA: NÃO" and ui["preview_count"] == 0 and ui["fits"]
    ready_all(host, clients)
    before = roster(host, clients)
    clients[0].send("fill_ai", value=True)
    assert roster(host, clients) == before
    host.send("toggle_ai_ui")
    enabled = converge(host, clients, lambda s: s["fill_with_ai"], "IA habilitada pelo botão real")
    assert enabled["config_revision"] == before["config_revision"] + 1
    assert not any(p["ready"] for p in enabled["players"].values())
    assert host.state["lobby_ai_ui"]["start_disabled"]
    for peer in [host, *clients]:
        ui = peer.read()["lobby_ai_ui"]
        assert ui["text"] == "PREENCHER COM IA: SIM (4)" and ui["preview_count"] == 4
    host.send("fill_ai", value=True)
    assert roster(host, clients) == enabled  # mesmo valor não invalida novamente
    host.send("toggle_ai_ui")
    disabled = converge(host, clients, lambda s: not s["fill_with_ai"], "IA desabilitada pelo botão")
    assert disabled["config_revision"] == enabled["config_revision"] + 1
    for peer in [host, *clients]:
        assert peer.state["lobby_ai_ui"]["preview_count"] == 0
    host.send("toggle_ai_ui")
    converge(host, clients, lambda s: s["fill_with_ai"], "IA reabilitada")
    if late:
        late.send("join", port=port, name="Chegou depois")
        joined = roster(host, [*clients, late])
        assert joined["fill_with_ai"]
        for peer in [host, *clients]:
            assert peer.state["lobby_ai_ui"]["text"] == "PREENCHER COM IA: SIM (3)"
            assert peer.state["lobby_ai_ui"]["preview_count"] == 3
        late.send("leave")
        assert_offline(late)
        left = roster(host, clients)
        assert left["fill_with_ai"]
        for peer in [host, *clients]:
            assert peer.state["lobby_ai_ui"]["preview_count"] == 4
    print("OK - lobby: opção host, clientes somente leitura, revisão/prontidão e vagas livres")


def test_full(godot):
    with cluster(godot) as spawn:
        host, client, departing = [spawn(name) for name in ("host", "client", "departing")]
        create_match(host, [client, departing])
        local_id = int(client.read()["race"]["local"])
        gone_id = int(departing.read()["race"]["local"])
        racers = [1, local_id]
        # Client calls its own manager directly and cannot advance even its local progress.
        client.send("local_fake_checkpoint")
        assert client.read()["race"]["rules"]["state"]["progress"][str(local_id)] == 0
        client.send("race_options", value=True)
        assert client.state["race"]["rules"]["options"] and not client.state["race"]["rules"]["paused"]
        client.send("race_options", value=False)
        # A wrong checkpoint does not advance progress.
        checkpoint(host, 1, 2)
        assert host.read()["race"]["rules"]["state"]["progress"]["1"] == 0
        # Remove an unfinished racer in the middle of the match.
        checkpoint(host, gone_id, 0)
        departing.send("race_leave")
        assert_offline(departing)
        roster(host, [client])
        sync_rules(host, [client], lambda s: gone_id not in s["standing"], "saída sem chegada")
        for racer in racers:
            checkpoint(host, racer, 0)
            sync_rules(host, [client], lambda s: s["progress"][str(racer)] == 1, "linha de largada")
        # Leave client slightly ahead after two laps, host catches up and finishes first.
        lap_sequence(host, [client], local_id, 2, [])
        observe(client, lambda r: r["rules"]["hud_lap"] == "3/3", "volta 3 no HUD cliente")
        lap_sequence(host, [client], 1, 3, [1])
        observe(host, lambda r: r["rules"]["results"], "painel parcial do host")
        assert not client.read()["race"]["rules"]["results"]
        # Finish the client's last lap from the already completed two.
        for index in range(1, host.read()["race"]["rules"]["checkpoints"]):
            checkpoint(host, local_id, index)
        checkpoint(host, local_id, 0)
        expected = sync_rules(host, [client], lambda s: s["finished"] == [1, local_id], "resultado final")
        assert expected["standing"] == expected["finished"]
        for peer in (host, client):
            rule = observe(peer, lambda r: r["rules"]["results"] and len(r["rules"]["rows"]) == 2,
                           "classificação final")["rules"]
            assert not rule["retry"]
            assert [x.replace(" (VOCE)", "") for x in rule["rows"]] == ["HOST", "PILOTO 1"]
        print(f"  Ordem de chegada (IDs de rede): {expected['finished']}; "
              f"checkpoints validados: {expected['progress']}; HUD: HOST, PILOTO 1")
        # A racer that has finished can leave the room; its arrival stays in the result.
        client.send("race_exit")
        assert_offline(client)
        roster(host, [])
        observe(host, lambda r: r["rules"]["state"] == expected and len(r["karts"]) == 1,
                "resultado preservado após saída de finalista")
        host.send("race_exit")
        assert_offline(host)
        host.await_state(lambda s: s["scene"] == MENU, "retorno ao menu multiplayer")
    print("OK - barreira, largada, 3 voltas, ordem/HUD/resultados iguais, saída antes/depois da chegada")


def test_ai(godot):
    with cluster(godot) as spawn:
        host, client, late = spawn("host"), spawn("client"), spawn("late")
        create_match(host, [client], fill=True, late=late)
        host.send("fill_ai", value=False)
        assert roster(host, [client])["fill_with_ai"]  # congelada durante corrida
        h = observe(host, lambda r: len(r["karts"]) == 6, "IA no host")
        c = observe(client, lambda r: len(r["karts"]) == 6, "réplicas IA")
        assert set(h["karts"]) == set(c["karts"])
        ai_ids = {"-1", "-2", "-3", "-4"}
        assert set(h["karts"]) >= ai_ids
        for key in ai_ids:
            assert h["karts"][key]["ai"] and not c["karts"][key]["ai"]
            assert h["karts"][key]["race_id"] == c["karts"][key]["race_id"] == int(key)
            assert h["karts"][key]["id"] == c["karts"][key]["id"]
            assert h["karts"][key]["physics"] and not c["karts"][key]["physics"]
        print(f"  IDs replicados: {sorted(h['karts'])}; IA somente no host: -1, -2, -3, -4")
        observe(host, lambda r: any(sum(v*v for v in r["karts"][key]["velocity"]) > 100
                                    for key in ai_ids), "IA em movimento")
        observe(client, lambda r: any(sum(v*v for v in r["karts"][key]["velocity"]) > 100
                                      for key in ai_ids), "movimento da IA replicado")
        host.send("race_options", value=True)
        assert not host.read()["race"]["rules"]["paused"]
        host.send("race_options", value=False)
        host.send("race_leave")
        assert_offline(client)
        assert_offline(host)
        host.await_state(lambda s: s["scene"] == MENU, "retorno do host")
        open_room(host)
        assert not host.state["snapshot"]["fill_with_ai"]
        host.send("leave")
    print("OK - grade preenchida, IDs e modelos iguais, IA e física exclusivamente no host")


def test_single_player(godot):
    with cluster(godot) as spawn:
        peer = spawn("single")
        peer.send("main_menu")
        peer.await_state(lambda s: s["scene"] == MAIN, "menu")
        peer.send("single_player")
        peer.await_state(lambda s: s["scene"] == SINGLE_PLAYER, "selecao")
        peer.send("start_single_player")
        peer.await_state(lambda s: s["scene"] == SINGLE_RACE, "corrida single-player")
        peer.send("watch_race")
        start = peer.await_state(lambda s: s["single_race"]["active"], "largada single-player")
        assert start["single_race"]["controller"] and start["single_race"]["camera"]
        assert start["single_race"]["local_id"] == 0
        assert_offline(peer)
        count = start["single_race"]["checkpoints"]
        sequence = [0] + (list(range(1, count)) + [0]) * 3
        for index in sequence:
            peer.send("checkpoint", peer=0, index=index)
            peer.await_state(lambda s: s["single_race"]["checkpoint_done"] == peer.sequence,
                             "checkpoint single-player")
        result = peer.await_state(lambda s: s["single_race"]["results"], "resultado single-player")
        assert result["single_race"]["finished"] and result["single_race"]["retry"]
        assert result["single_race"]["lap"] == 3
        assert result["single_race"]["progress"] == 1 + 3 * count
        assert result["single_race"]["confetti"] == 2
        peer.send("retry_single_player")
        fresh = peer.await_state(lambda s: "single_race" in s and not s["single_race"]["finished"]
                                 and s["single_race"]["active"], "nova corrida")["single_race"]
        assert fresh["confetti"] == fresh["particles"] == fresh["offset"] == 0
        assert not fresh["pass_audio"]
        assert_offline(peer)
    print("OK - single-player: largada, controlador/camera, 3 voltas e resultados com repetir")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    add_transport_option(parser)
    args = parser.parse_args()
    environ["PBR_TEST_TRANSPORT"] = args.transport
    test_full(args.godot)
    test_ai(args.godot)
    test_single_player(args.godot)
