"""Testa caixas, inventários e HUD em processos reais do jogo via ENet."""
import argparse

from run_full_lan_race_tests import checkpoint, lap_sequence
from run_lobby_tests import (
    MAIN, MENU, SINGLE_PLAYER, SINGLE_RACE, assert_offline, assert_racing,
    cluster, open_room, ready_all, roster,
)


ICONS = {
    "nitro": "nitro_03_slot_spritesheet.png",
    "oil_slick": "oleo_03_slot_spritesheet.png",
    "raccoon_bag": "guanxim_03_slot_spritesheet.png",
    "shiled": "escudo_03_slot_spritesheet.png",
}


def item_state(peer, predicate, description, timeout=12):
    return peer.await_state(
        lambda s: bool(items := s.get("race", {}).get("rules", {}).get("items"))
        and predicate(items), description, timeout,
    )["race"]["rules"]["items"]


def pose(host, box, offsets):
    host.send("item_pose", box=box, offsets=offsets)
    return item_state(host, lambda items: items["pose_done"] == host.sequence, "contato com caixa")


def box_state(peer, box, available):
    return item_state(
        peer, lambda items: items["boxes"][str(box)]["available"] is available
        and items["boxes"][str(box)]["visible"] is available, f"caixa {box} disponível={available}",
    )


def hud_matches(hud, item):
    return (hud["slot"] and hud["icon_visible"] == bool(item)
            and hud["texture"].rsplit("/", 1)[-1] == ICONS.get(item, ""))


def verify_huds(host, clients, inventories):
    for peer in (host, *clients):
        local_id = peer.read()["race"]["local"]
        expected = inventories[local_id]
        state = item_state(peer, lambda items: items["local_item"] == expected
                           and hud_matches(items["hud"], expected), "HUD do piloto local")
        if peer is not host:
            assert not any(state["inventories"].values()), "cliente mantém inventário oficial"


def verify_teardown(peer):
    assert_offline(peer)
    cleaned = peer.await_state(
        lambda s: s["scene"] == MENU and "item_teardown" in s,
        "destruição da cena LAN",
    )["item_teardown"]
    assert cleaned == {"room": 0, "start": 0, "boxes": 0, "respawns": 0,
                       "local_item": "", "sequence": 0}


def start_match(host, clients, fill=False):
    port = open_room(host)
    for index, peer in enumerate(clients):
        peer.send("join", port=port, name=f"Piloto {index}")
        roster(host, clients[:index + 1])
    if fill:
        host.send("fill_ai", value=True)
        assert roster(host, clients)["fill_with_ai"]
    for peer in (host, *clients):
        peer.send("watch_items")
    ready_all(host, clients)
    host.send("start")
    assert_racing(host, clients)


def test_lan(godot):
    with cluster(godot) as spawn:
        host, client, departing = [spawn(label) for label in ("host", "client", "departing")]
        clients = (client, departing)
        peers = (host, *clients)
        start_match(host, clients)

        initial = item_state(host, lambda items: items["sequence"] == 1, "estado inicial")
        assert set(initial["boxes"]) == {str(i) for i in range(10)}
        assert all(box["visible"] and box["available"] and not box["monitoring"]
                   for box in initial["boxes"].values())
        verify_huds(host, clients, initial["inventories"])
        for peer in clients:
            mirror = item_state(peer, lambda items: items["sequence"] == 1, "caixas da réplica")
            assert mirror["boxes"] == initial["boxes"]
        before_start = pose(host, 0, {"1": [0, 0]})
        assert not host.read()["race"]["active"]
        assert before_start["boxes"]["0"]["available"] and not any(before_start["inventories"].values())
        pose(host, 0, {"1": [0, 240]})
        print("OK - dez caixas equivalentes, estado inicial, HUD vazia e bloqueio antes da largada")

        for peer in peers:
            peer.await_state(lambda s: s["race"]["active"], "largada")
        client.send("replica_respawn_immediately", box=0)
        client_id, gone_id = (peer.read()["race"]["local"] for peer in clients)
        host.send("invalid_item_states", peer=int(client_id))
        valid_sequence = host.read()["race"]["rules"]["items"]["sequence"]
        item_state(client, lambda items: items["sequence"] == valid_sequence, "estado após RPCs inválidos")
        for observed in client.history:
            items = observed.get("race", {}).get("rules", {}).get("items", {})
            assert items.get("sequence", 0) <= valid_sequence
            if items:
                assert all(box["available"] for box in items["boxes"].values())
                assert items["local_item"] == ""
        print("OK - estados antigos, sala/início incorretos, item e caixas inválidos rejeitados")

        # Ambos entram na mesma área no mesmo tick. O vencedor depende da ordem dos sinais.
        pose(host, 0, {"1": [-15, 0], client_id: [15, 0]})
        contested = box_state(host, 0, False)
        equipped = [racer for racer, item in contested["inventories"].items() if item]
        assert len(equipped) == 1 and equipped[0] in ("1", client_id)
        for peer in clients:
            box_state(peer, 0, False)
        verify_huds(host, clients, contested["inventories"])
        winner = equipped[0]
        loser = client_id if winner == "1" else "1"

        occupied = pose(host, 1, {winner: [0, 0]})
        assert int(winner) in occupied["boxes"]["1"]["overlapping"]
        assert occupied["boxes"]["1"]["available"]
        assert occupied["inventories"] == contested["inventories"]
        pose(host, 1, {winner: [0, 240], loser: [0, 0]})
        solo = box_state(host, 1, False)
        assert solo["inventories"][loser] in ICONS
        verify_huds(host, clients, solo["inventories"])
        host.send("use_item")
        client.send("use_item")
        assert box_state(host, 1, False)["inventories"] == solo["inventories"]
        print("OK - disputa no mesmo tick, slot ocupado, coleta do host e do cliente e HUD individual")

        pose(host, 2, {gone_id: [0, 0]})
        picked = box_state(host, 2, False)
        assert picked["inventories"][gone_id] in ICONS
        verify_huds(host, clients, picked["inventories"])
        departing.send("race_leave")
        verify_teardown(departing)
        roster(host, [client])
        item_state(host, lambda items: items["inventories"].get(gone_id) == "",
                   "inventário oficial limpo na desconexão")
        for peer in (host, client):
            respawned = box_state(peer, 0, True)
            assert respawned["boxes"]["0"]["monitoring"] is (peer is host)
            assert respawned["inventories"]["1"] == (solo["inventories"]["1"] if peer is host else "")
        print("OK - respawn publicado pelo host e limpeza do piloto desconectado")

        checkpoint(host, 1, 0)
        lap_sequence(host, [client], 1, 3, [1])
        finished = pose(host, 0, {"1": [0, 0]})
        assert finished["boxes"]["0"]["available"] and finished["inventories"]["1"] == ""
        assert hud_matches(finished["hud"], "") and not finished["closed"]
        assert finished["inventories"][client_id] == solo["inventories"][client_id]
        checkpoint(host, int(client_id), 0)
        lap_sequence(host, [client], int(client_id), 3, [1, int(client_id)])
        for peer in (host, client):
            final = item_state(peer, lambda items: all(not box["visible"] for box in items["boxes"].values()),
                               "fim da coleta e das caixas")
            assert not any(final["inventories"].values()) and final["respawns"] == 0
            assert final["local_item"] == "" and hud_matches(final["hud"], "")
        host.send("race_exit")
        for peer in (host, client):
            verify_teardown(peer)
        print("OK - chegada individual, inventários/caixas ao fim e limpeza da sala nas duas máquinas")


def test_lan_ai(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host-ai"), spawn("client-ai")
        start_match(host, [client], fill=True)
        host.await_state(lambda s: s["race"]["active"], "largada com IA")
        host.send("ai_use_immediately", peer=-1)
        pose(host, 0, {"-1": [0, 0]})
        collected = box_state(host, 0, False)
        assert collected["inventories"]["-1"] in ICONS
        # A IA volta a dirigir depois do teleporte; o intervalo de uso é zero.
        host.await_state(
            lambda s: sum(v*v for v in s["race"]["karts"]["-1"]["velocity"]) > 100,
            "IA voltou a dirigir com item equipado",
        )
        retained = box_state(host, 0, False)
        assert retained["inventories"]["-1"] == collected["inventories"]["-1"]
        assert retained["respawns"] > 0
        host.send("race_leave")
        verify_teardown(host)
        verify_teardown(client)
    print("OK - IA coleta e mantém item na LAN; saída do host cancela respawn pendente")


def test_single_player(godot):
    with cluster(godot) as spawn:
        peer = spawn("single")
        peer.send("main_menu")
        peer.await_state(lambda s: s["scene"] == MAIN, "menu principal")
        peer.send("single_player")
        peer.await_state(lambda s: s["scene"] == SINGLE_PLAYER, "seleção")
        peer.send("start_single_player")
        peer.await_state(lambda s: s["scene"] == SINGLE_RACE, "corrida single-player")
        peer.send("watch_items")
        peer.await_state(lambda s: s["single_race"]["active"], "largada single-player")
        peer.send("item_pose", box=0, offsets={"0": [0, 0]})
        collected = peer.await_state(
            lambda s: (items := s["single_race"]["items"])["pose_done"] == peer.sequence
            and bool(items["equipped"]), "coleta single-player",
        )["single_race"]["items"]
        assert not collected["box"]["available"] and hud_matches(collected["hud"], collected["equipped"])
        peer.send("item_pose", box=0, offsets={"0": [0, 240]})
        peer.await_state(lambda s: s["single_race"]["items"]["pose_done"] == peer.sequence, "saída da área")
        peer.send("use_item")
        peer.await_state(lambda s: hud_matches(s["single_race"]["items"]["hud"], ""), "uso single-player")
        peer.await_state(
            lambda s: (box := s["single_race"]["items"]["box"])["available"]
            and box["visible"] and box["monitoring"], "respawn single-player",
        )
    print("OK - single-player: coleta, ícone, uso e respawn próprios")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    args = parser.parse_args()
    test_lan(args.godot)
    test_lan_ai(args.godot)
    test_single_player(args.godot)
