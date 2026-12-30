"""Testa caixas, inventários e HUD em processos reais do jogo via ENet."""
import argparse
from os import environ
from pathlib import Path
from tempfile import TemporaryDirectory
from time import sleep
from unittest.mock import patch

from run_full_lan_race_tests import checkpoint, lap_sequence
from run_lan_menu_tests import button, key, pad, read_menu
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
PROBE = "test_use_probe"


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
            and hud["texture"].rsplit("/", 1)[-1] == ICONS.get("nitro" if item == PROBE else item, ""))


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
                       "local_item": "", "sequence": 0, "use_inputs": 0,
                       "local_grant": 0, "sent_use": 0}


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
    return assert_racing(host, clients)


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


def items_now(peer):
    return peer.read()["race"]["rules"]["items"]


def slot(peer, item, revision=None):
    return item_state(peer, lambda state: state["local_item"] == item
                      and (revision is None or state["local_grant"] == revision)
                      and hud_matches(state["hud"], item), f"HUD com {item or 'slot vazio'}")


def grant(host, peer, item=PROBE):
    peer_id = peer.read()["race"]["local"]
    host.send("item_grant", peer=peer_id, id=item)
    return slot(peer, item, items_now(host)["grants"][peer_id])


def raw_use(host, client, *requests):
    previous_receipts = items_now(host)["receipts"]
    client.send("raw_item_use", requests=requests)
    if client is host:
        return items_now(host)
    client_id = client.state.get("race", {}).get("local")
    return item_state(host, lambda state: any(receipt == client.sequence
                      for peer, receipt in state["receipts"].items()
                      if peer == client_id or (client_id is None and peer not in previous_receipts)),
                      "recebimento dos RPCs de uso no host")


def tap(peer, code):
    key(peer, code, True)
    key(peer, code, False)


def verify_lan_item_input(host, client, snapshot):
    client_id = client.read()["race"]["local"]
    room, start = snapshot["room_id"], snapshot["start_id"]
    host_grant = grant(host, host)["local_grant"]
    client_grant = grant(host, client)["local_grant"]
    assert not host.read()["race"]["active"]
    tap(host, "Space")
    pad(client, "A", True)
    premature = raw_use(host, client, [room, start, 1, client_grant])
    assert not premature["attempts"] and not premature["use_sequences"]
    assert raw_use(host, host, [room, start, 1, host_grant])["grants"]["1"] == host_grant
    assert not items_now(host)["sent_use"] and not items_now(client)["sent_use"]

    for peer in (host, client):
        peer.await_state(lambda state: state["race"]["active"], "largada")
    key(host, "Space", True)
    key(host, "Space", True, echo=True)
    key(host, "Space", False)
    first_use = slot(host, "")
    assert first_use["activations"] == {"1": 1} and first_use["sent_use"] == 1
    held = slot(client, PROBE)
    assert held["sent_use"] == 0 and held["local_grant"] == client_grant

    pad(client, "A", False)
    pad(client, "A", True)
    used = slot(client, "")
    assert items_now(host)["activations"] == {"1": 1, client_id: 1}
    assert used["sent_use"] == 1 and used["hud_changes"] == 2
    assert items_now(host)["hud_changes"] == 2
    equipped = grant(host, client)
    assert equipped["local_grant"] > client_grant
    sleep(0.35)
    assert slot(client, PROBE)["sent_use"] == 1
    assert items_now(host)["activations"][client_id] == 1
    pad(client, "A", False)

    client.send("esc")
    assert read_menu(client)["main"]
    tap(client, "Space")
    assert not read_menu(client)["open"] and slot(client, PROBE)["sent_use"] == 1
    client.send("esc")
    button(client, "%OptionsButton")
    button(client, "Options/Tabs/Controls")
    button(client, ".", binding="use_item")
    tap(client, "E")
    assert client.state["race"]["rules"]["options"]
    tap(client, "E")
    assert slot(client, PROBE)["sent_use"] == 1
    client.send("esc")
    button(client, "%Exit")
    assert read_menu(client)["confirmation"]
    tap(client, "E")
    assert read_menu(client)["confirmation"] and slot(client, PROBE)["sent_use"] == 1
    client.send("esc")
    tap(client, "Down")
    assert read_menu(client)["focus"] == "Continue"
    pad(client, "A", True)
    pad(client, "A", False)
    assert not read_menu(client)["open"] and slot(client, PROBE)["sent_use"] == 1
    tap(client, "Space")
    assert slot(client, PROBE)["sent_use"] == 1
    tap(client, "E")
    assert slot(client, "")["sent_use"] == 2
    assert items_now(host)["activations"][client_id] == 2
    print("OK - uso do host e cliente, largada, HUD individual, teclado remapeado, controle e menus")
    return equipped["local_grant"]


def verify_use_validation(host, client, snapshot, prior_grant):
    client_id = client.read()["race"]["local"]
    room, start = snapshot["room_id"], snapshot["start_id"]
    for item in ICONS:
        equipped = grant(host, host, item)
        host.send("use_item")
        retained = slot(host, item)
        assert retained["local_grant"] == equipped["local_grant"]
        assert retained["use_sequences"]["1"] == equipped["sent_use"] + 1
    grant(host, host, "")

    tap(client, "E")
    tap(client, "E")
    assert slot(client, "")["sent_use"] == 2
    before = items_now(host)["attempts"]
    empty = raw_use(host, client, [room, start, 10, 0])
    assert empty["use_sequences"][client_id] == 10 and empty["attempts"] == before
    host.send("item_grant", box=0, id=PROBE)
    pose(host, 0, {client_id: [0, 0]})
    box_state(host, 0, False)
    collected = slot(client, PROBE)
    assert collected["local_grant"] > prior_grant
    refreshed = grant(host, client)
    assert refreshed["hud_changes"] == collected["hud_changes"]
    current_grant = refreshed["local_grant"]
    assert current_grant > collected["local_grant"]

    wrong = raw_use(host, client, [room + 1, start, 500, current_grant],
                    [room, start + 1, 500, current_grant], [room, start, 2**31, current_grant])
    assert wrong["use_sequences"][client_id] == 10 and wrong["attempts"] == before
    sleep(0.7)
    stale = raw_use(host, client, [room, start, 10, 0], [room, start, 10, current_grant],
                    [room, start, 9, current_grant], [room, start, 11, prior_grant])
    assert stale["use_sequences"][client_id] == 11 and stale["attempts"] == before
    assert stale["grants"][client_id] == current_grant

    sleep(0.7)
    flood = [[room, start, seq, 0] for seq in range(100, 112)]
    limited_request = [room, start, 112, current_grant]
    limited = raw_use(host, client, *flood, limited_request)
    assert limited["use_sequences"][client_id] == 112 and limited["attempts"] == before
    assert limited["grants"][client_id] == current_grant
    sleep(0.7)
    assert raw_use(host, client, limited_request)["attempts"] == before
    host.send("probe_succeeds", value=False)
    failed = raw_use(host, client, [room, start, 113, current_grant])
    assert failed["attempts"][client_id] == before[client_id] + 1
    assert failed["activations"][client_id] == 2 and failed["grants"][client_id] == current_grant
    assert slot(client, PROBE)["local_grant"] == current_grant
    host.send("probe_succeeds", value=True)
    consumed = raw_use(host, client, [room, start, 114, current_grant], [room, start, 114, current_grant])
    assert consumed["activations"][client_id] == 3 and consumed["grants"][client_id] == 0
    slot(client, "")
    print("OK - quatro itens bloqueados, slot vazio, sessão inválida, repetição, atraso, limite e falha de ativação")


def test_authoritative_use(godot):
    with cluster(godot) as spawn:
        host = spawn("host-use")
        with patch.dict(environ, PIXEL_BROS_TEST_SETTINGS=str(host.directory / "client-use.cfg")):
            client = spawn("client-use")
        client.send("watch_menu")
        snapshot = start_match(host, [client])
        client_id = client.read()["race"]["local"]
        for peer in (host, client):
            peer.send("install_use_probe")
        prior_grant = verify_lan_item_input(host, client, snapshot)
        verify_use_validation(host, client, snapshot, prior_grant)
        client_grant = grant(host, client)["local_grant"]
        sequences = items_now(host)["use_sequences"]
        outsider = spawn("outsider-use")
        host.send("allow_unadmitted_enet", value=True)
        outsider.send("raw_join", port=int(host.read()["endpoints"][0].rsplit(":", 1)[1]))
        outsider.await_state(lambda state: state["network"] == 3, "ENet conectado sem admissão")
        ignored = raw_use(host, outsider, [snapshot["room_id"], snapshot["start_id"], 1, client_grant])
        assert ignored["use_sequences"] == sequences
        assert ignored["grants"][client_id] == client_grant
        assert roster(host, [client]) == snapshot
        outsider.send("leave")
        host.send("allow_unadmitted_enet", value=False)

        checkpoint(host, int(client_id), 0)
        lap_sequence(host, [client], int(client_id), 3, [int(client_id)])
        slot(client, "")
        assert client_id not in items_now(host)["use_sequences"]
        host.send("item_grant", peer=client_id, id=PROBE)
        finished_grant = items_now(host)["grants"][client_id]
        tap(client, "E")
        assert slot(client, "")["sent_use"] == 0
        after_finish = raw_use(host, client, [snapshot["room_id"], snapshot["start_id"], 115, finished_grant])
        assert client_id not in after_finish["use_sequences"] and after_finish["grants"][client_id] == finished_grant
        assert after_finish["activations"][client_id] == 3
        host.send("race_leave")
        for peer in (host, client):
            verify_teardown(peer)

        fresh = start_match(host, [client])
        assert fresh["room_id"] != snapshot["room_id"]
        new_id = client.read()["race"]["local"]
        for peer in (host, client):
            peer.send("install_use_probe")
            peer.await_state(lambda state: state["race"]["active"], "nova largada")
            initial = slot(peer, "")
            assert initial["sent_use"] == initial["local_grant"] == 0
            assert not initial["attempts"] and not initial["use_sequences"]
        new_grant = grant(host, client)["local_grant"]
        assert new_grant == 1
        stale_race = raw_use(host, client, [snapshot["room_id"], snapshot["start_id"], 1, new_grant])
        assert not stale_race["use_sequences"] and stale_race["grants"][new_id] == new_grant
        tap(client, "E")
        assert slot(client, "")["sent_use"] == 1
        assert items_now(host)["use_sequences"] == {new_id: 1}
        grant(host, client)
        client.send("race_leave")
        verify_teardown(client)
        roster(host, [])
        disconnected = items_now(host)
        assert not disconnected["use_sequences"] and disconnected["grants"][new_id] == 0
        host.send("race_leave")
        verify_teardown(host)
    print("OK - peer sem admissão, chegada, desconexão, nova corrida e pacote de sessão anterior")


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
        for item in ICONS:
            peer.send("item_grant", id=item)
            peer.send("use_item")
            peer.await_state(lambda state: state["single_race"]["items"]["used"].get("local") == item,
                             f"ativação single-player de {item}")
        peer.send("ai_use_immediately")
        peer.send("item_grant", id="nitro", pilot="ai")
        peer.await_state(lambda state: state["single_race"]["items"]["used"].get("ai") == "nitro",
                         "ativação single-player pela IA")
    print("OK - single-player: coleta, ícone, respawn, uso dos quatro itens e uso pela IA")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", required=True)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="pbr-items-settings-") as temp, patch.dict(
            environ, PIXEL_BROS_TEST_SETTINGS=str(Path(temp) / "settings.cfg")):
        test_lan(args.godot)
        test_lan_ai(args.godot)
        test_authoritative_use(args.godot)
        test_single_player(args.godot)
