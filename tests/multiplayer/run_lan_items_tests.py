"""Testa caixas, inventários e os quatro itens em processos Godot reais."""
import argparse
from contextlib import nullcontext
from math import dist, pi
from os import environ
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event
from time import monotonic, sleep
from unittest import FunctionTestCase, TestSuite, TextTestRunner
from unittest.mock import patch

from run_full_lan_race_tests import checkpoint, lap_sequence
from run_lan_menu_tests import button, capture, key, pad, read_menu
from run_lan_race_tests import drive, impaired_link
from run_lobby_tests import (
    MAIN, MENU, RACING, SINGLE_PLAYER, SINGLE_RACE, assert_offline, assert_racing,
    add_transport_option, cluster, is_online, open_room, ready_all, roster,
)


ICONS = {
    "nitro": "nitro_03_slot_spritesheet.png",
    "oil_slick": "oleo_03_slot_spritesheet.png",
    "raccoon_bag": "guanxim_03_slot_spritesheet.png",
    "shiled": "escudo_03_slot_spritesheet.png",
}
PROBE = "test_use_probe"
NITRO_START, NITRO_END, SHIELD_START, SHIELD_BLOCK, SHIELD_BREAK, SHIELD_EXPIRE = range(1, 7)
SHIELD_SOUNDS = {
    SHIELD_START: "largada_go.wav",
    SHIELD_BLOCK: "colisao_barreira_pista.wav",
    SHIELD_BREAK: "colisao_barreira_pista.wav",
    SHIELD_EXPIRE: "largada_beep_contagem.wav",
}
HAZARD_INITIAL, HAZARD_SPAWN, HAZARD_IMPACT, HAZARD_CLOSE = range(4)
APPLIED, BLOCKED = 1, 2
PICKUP_SOUND = "item_caixa_coletada_01.wav"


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


def verify_teardown(peer, effects=False, hazards=False, pickup_count=None, *, timeout=12):
    assert_offline(peer, timeout=timeout)
    cleaned = peer.await_state(
        lambda s: s["scene"] == MENU and "item_teardown" in s,
        "destruição da cena LAN",
    )["item_teardown"].copy()
    expected = {"room": 0, "start": 0, "boxes": 0, "respawns": 0,
                "local_item": "", "sequence": 0, "use_inputs": 0,
                "local_grant": 0, "sent_use": 0, "pickup_audio_clean": True,
                "grants_clean": True}
    count = cleaned.pop("pickup_audio_count")
    if pickup_count is not None:
        assert count == pickup_count, (peer.label, count, pickup_count)
    if effects:
        expected["effects_clean"] = True
    if hazards:
        expected["hazards_clean"] = True
    assert cleaned == expected


def verify_pickup_sound(playbacks, count, *, spatial=False, volume_errors=None):
    assert len(playbacks) == count, playbacks
    for playback in playbacks:
        assert playback["stream"] == PICKUP_SOUND and playback["bus"] == "SFX", playback
        assert playback["spatial"] is spatial, playback
        if not abs(playback["volume_db"] - 6.857) < 0.001:
            if volume_errors is None:
                raise AssertionError(playback)
            volume_errors.append(playback)


def pickup_audio(peer, count, *, volume_errors=None):
    observed = item_state(peer, lambda items: len(items["pickup_audio"]) >= count,
                          f"{count} reproduções de coleta em {peer.label}")
    verify_pickup_sound(observed["pickup_audio"], count, volume_errors=volume_errors)


def prepare_match(host, clients, fill=False, port=None, effects=False, hazards=False):
    if port is None:
        port = open_room(host)
    for index, peer in enumerate(clients):
        peer.send("join", port=port, name=f"Piloto {index}")
        roster(host, clients[:index + 1])
    if fill:
        host.send("fill_ai", value=True)
        assert roster(host, clients)["fill_with_ai"]
    for peer in (host, *clients):
        peer.send("watch_items")
        if effects:
            peer.send("watch_effects")
        if hazards:
            peer.send("watch_hazards", audio=True)
    ready_all(host, clients)


def start_match(host, clients, **options):
    prepare_match(host, clients, **options)
    host.send("start")
    return assert_racing(host, clients)


def test_lan(godot):
    volume_errors = []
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
        for peer in peers:
            pickup_audio(peer, 0, volume_errors=volume_errors)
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
        host.send("item_grant", box=0, id="oil_slick")
        host.send("item_grant", box=1, id="raccoon_bag")
        pose(host, 0, {"1": [-15, 0], client_id: [15, 0]})
        contested = box_state(host, 0, False)
        equipped = [racer for racer, item in contested["inventories"].items() if item]
        assert len(equipped) == 1 and equipped[0] in ("1", client_id)
        for peer in clients:
            box_state(peer, 0, False)
        verify_huds(host, clients, contested["inventories"])
        winner = equipped[0]
        loser = client_id if winner == "1" else "1"
        for peer in peers:
            pickup_audio(peer, int(peer.read()["race"]["local"] == winner), volume_errors=volume_errors)

        occupied = pose(host, 1, {winner: [0, 0]})
        assert int(winner) in occupied["boxes"]["1"]["overlapping"]
        assert occupied["boxes"]["1"]["available"]
        assert occupied["inventories"] == contested["inventories"]
        for peer in peers:
            pickup_audio(peer, int(peer.read()["race"]["local"] == winner), volume_errors=volume_errors)
        pose(host, 1, {winner: [0, 240], loser: [0, 0]})
        solo = box_state(host, 1, False)
        assert solo["inventories"][loser] in ICONS
        verify_huds(host, clients, solo["inventories"])
        assert box_state(host, 1, False)["inventories"] == solo["inventories"]
        for peer, count in zip(peers, (1, 1, 0)):
            pickup_audio(peer, count, volume_errors=volume_errors)
        print("OK - disputa no mesmo tick, slot ocupado, coleta do host e do cliente e HUD individual")

        pose(host, 2, {gone_id: [0, 0]})
        picked = box_state(host, 2, False)
        assert picked["inventories"][gone_id] in ICONS
        verify_huds(host, clients, picked["inventories"])
        departing.send("race_leave")
        verify_teardown(departing, pickup_count=1)
        roster(host, [client])
        item_state(host, lambda items: items["inventories"].get(gone_id) == "",
                   "inventário oficial limpo na desconexão")
        for peer in (host, client):
            respawned = box_state(peer, 0, True)
            assert respawned["boxes"]["0"]["monitoring"] is (peer is host)
            assert respawned["inventories"]["1"] == (solo["inventories"]["1"] if peer is host else "")
            pickup_audio(peer, 1, volume_errors=volume_errors)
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
            verify_teardown(peer, pickup_count=1)
        print("OK - chegada individual, inventários/caixas ao fim e limpeza da sala nas duas máquinas")
    assert not volume_errors, volume_errors


def test_lan_ai(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host-ai"), spawn("client-ai")
        start_match(host, [client], fill=True, effects=True, hazards=True)
        host.await_state(lambda s: s["race"]["active"], "largada com IA")
        host.send("item_grant", box=0, id="oil_slick")
        pose(host, 0, {"-1": [0, 0]})
        collected = box_state(host, 0, False)
        assert collected["inventories"]["-1"] == "oil_slick"
        # A IA volta a dirigir depois do teleporte; o intervalo de uso é zero.
        host.await_state(
            lambda s: sum(v*v for v in s["race"]["karts"]["-1"]["velocity"]) > 100,
            "IA voltou a dirigir com item equipado",
        )
        host.send("ai_use_immediately", peer=-1)
        hazard_state(client, lambda s: any(entity["item"] == "oil_slick" and entity["owner"] == -1
                                          for entity in s["entities"].values()), "óleo solto pela IA")
        assert items_now(host)["inventories"]["-1"] == ""
        host.send("item_grant", box=1, id="raccoon_bag")
        pose(host, 1, {"-1": [0, 0]})
        box_state(host, 1, False)
        hazard_state(client, lambda s: any(entity["item"] == "raccoon_bag" and entity["owner"] == -1
                                          for entity in s["entities"].values()), "Guaxinim solto pela IA")
        assert items_now(host)["inventories"]["-1"] == ""
        peers = (host, client)
        entity, _ = launch_hazard(host, host, peers, "oil_slick")
        collide(host, entity, ["-1"], velocity=140)
        consumed(peers, entity)
        hazard_state(host, lambda s: s["oil"]["-1"]["active"], "IA derrapou após colisão")
        hazard_state(host, lambda s: not s["oil"]["-1"]["active"], "IA voltou a dirigir")
        entity, _ = launch_hazard(host, host, peers, "raccoon_bag")
        collide(host, entity, ["-1"])
        assert all(not s["overlay"]["visible"] for s in consumed(peers, entity))

        host.send("item_grant", box=2, id="nitro", duration=12)
        pose(host, 2, {"-1": [0, 0]})
        box_state(host, 2, False)
        for peer in (host, client):
            effect(peer, "-1", lambda state: state["nitro"] and state["visible_flames"], "Nitro da IA")
        assert items_now(host)["inventories"]["-1"] == ""
        host.send("item_grant", box=3, id="shiled", duration=12)
        pose(host, 3, {"-1": [0, 0]})
        box_state(host, 3, False)
        for peer in (host, client):
            effect(peer, "-1", lambda state: state["charges"] == 2 and state["shield_visible"] and state["nitro"],
                   "escudo da IA com Nitro ativo")
        assert items_now(host)["inventories"]["-1"] == ""
        checkpoint(host, -1, 0)
        lap_sequence(host, [client], -1, 3, [-1])
        for peer in (host, client):
            effect(peer, "-1", effect_clean, "efeitos removidos na chegada da IA")
        host.send("race_leave")
        verify_teardown(host, effects=True, hazards=True, pickup_count=0)
        verify_teardown(client, effects=True, hazards=True, pickup_count=0)
    print("OK - IA coleta e usa os quatro itens, colide com as duas armadilhas e limpa efeitos ao chegar")


def items_now(peer):
    return peer.read()["race"]["rules"]["items"]


def slot(peer, item, revision=None):
    return item_state(peer, lambda state: state["local_item"] == item
                      and (revision is None or state["local_grant"] == revision)
                      and hud_matches(state["hud"], item), f"HUD com {item or 'slot vazio'}")


def grant(host, peer, item=PROBE, **options):
    peer_id = peer.read()["race"]["local"]
    host.send("item_grant", peer=peer_id, id=item, **options)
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
    remote_use = item_state(host, lambda s: s["use_sequences"].get(client_id) == 1,
                            "primeiro uso remoto processado no host")
    assert remote_use["activations"] == {"1": 1, client_id: 1}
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
    remapped_use = item_state(host, lambda s: s["use_sequences"].get(client_id) == 2,
                              "uso remoto remapeado processado no host")
    assert remapped_use["activations"][client_id] == 2
    print("OK - uso do host e cliente, largada, HUD individual, teclado remapeado, controle e menus")
    return equipped["local_grant"]


def verify_use_validation(host, client, snapshot, prior_grant):
    client_id = client.read()["race"]["local"]
    room, start = snapshot["room_id"], snapshot["start_id"]
    equipped = grant(host, host, "oil_slick")
    host.send("toggle_hazard_scene", id="oil_slick")
    host.send("use_item")
    retained = slot(host, "oil_slick")
    assert retained["local_grant"] == equipped["local_grant"]
    assert retained["use_sequences"]["1"] == equipped["sent_use"] + 1
    host.send("toggle_hazard_scene", id="oil_slick")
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
    print("OK - slot vazio, sessão inválida, repetição, atraso, limite e falha de criação sem consumir o óleo")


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
        room = host.read()
        if is_online():
            target = room["invite"]
        else:
            host.send("allow_unadmitted_enet", value=True)
            target = int(room["endpoints"][0].rsplit(":", 1)[1])
        outsider.send("raw_join", port=target)
        outsider.await_state(lambda state: state["network"] == 3, "transporte conectado sem admissão")
        ignored = raw_use(host, outsider, [snapshot["room_id"], snapshot["start_id"], 1, client_grant])
        assert ignored["use_sequences"] == sequences
        assert ignored["grants"][client_id] == client_grant
        assert roster(host, [client]) == snapshot
        outsider.send("leave")
        if not is_online():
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
        other_grant = grant(host, host)["local_grant"]
        assert other_grant != items_now(host)["grants"][new_id]
        forged = raw_use(host, client, [fresh["room_id"], fresh["start_id"], 2, other_grant])
        assert forged["grants"]["1"] == other_grant and forged["activations"] == {new_id: 1}
        client.send("race_leave")
        verify_teardown(client)
        roster(host, [])
        disconnected = items_now(host)
        assert not disconnected["use_sequences"] and disconnected["grants"][new_id] == 0
        host.send("race_leave")
        verify_teardown(host)
    print("OK - peer sem admissão, chegada, desconexão, nova corrida e pacote de sessão anterior")


def effect(peer, racer, predicate, description):
    return item_state(peer, lambda items: racer in items["effects"] and predicate(items["effects"][racer]),
                      description)["effects"][racer]


def effect_clean(state):
    return (not state["nitro"] and state["charges"] == 0
            and state["nitro_left"] == state["shield_left"] == state["visible_flames"] == 0
            and not state["shield_visible"] and not state["turbo_playing"] and not state["shield_playing"])


def count_event(state, event):
    return sum(entry["event"] == event for entry in state["events"])


def collect(host, peer, box, item, **options):
    racer = peer.read()["race"]["local"]
    host.send("item_grant", box=box, id=item, **options)
    pose(host, box, {racer: [0, 0]})
    box_state(host, box, False)
    return slot(peer, item)


def wait_effect_grid(host, clients):
    for peer in (host, *clients):
        for racer in peer.read()["race"]["karts"]:
            idle = effect(peer, racer, lambda state: state["revision"] == 1, "estado inicial do kart")
            assert effect_clean(idle) and not idle["events"]
        peer.await_state(lambda state: state["race"]["active"], "largada para testar efeitos")


def test_pickup_audio(godot):
    with cluster(godot) as spawn:
        host, client, observer = (spawn(label) for label in ("host-audio", "client-audio", "observer-audio"))
        prepare_match(host, [client, observer])
        observer.send("delay_grid_ack", milliseconds=2500)
        host.send("start")
        host.await_state(lambda s: s["phase"] == RACING and s.get("race", {}).get("rules", {}).get("items"),
                         "grade antes do estado inicial")
        assert items_now(host)["sequence"] == 0
        client_id = client.read()["race"]["local"]
        host.send("item_grant", peer=client_id, id="nitro", publish=False)
        assert items_now(host)["sequence"] == 0
        assert_racing(host, [client, observer])
        slot(client, "nitro", revision=1)
        for peer in (host, client, observer):
            peer.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "largada")
            pickup_audio(peer, 0)
        observer_id = observer.read()["race"]["local"]
        client.send("use_item")
        slot(client, "")

        pickup = collect(host, client, 0, "nitro")
        pickup_audio(client, 1)
        host.send("replay_item_state", peer=client_id)
        client.send("use_item")
        slot(client, "")
        pickup_audio(client, 1)

        repeated = collect(host, client, 1, "nitro")
        assert repeated["local_grant"] > pickup["local_grant"]
        pickup_audio(client, 2)
        client.send("use_item")
        slot(client, "")
        grant(host, client, "nitro")
        pickup_audio(client, 2)
        pickup_audio(host, 0)
        pickup_audio(observer, 0)

        observer.send("leave_on_pickup")
        pose(host, 2, {observer_id: [0, 0]})
        box_state(host, 2, False)
        verify_teardown(observer, pickup_count=0)
        host.send("race_leave")
        verify_teardown(host, pickup_count=0)
        verify_teardown(client, pickup_count=2)
    print("OK - reprodução real no SFX, concessões iguais, replay, consumo, atualização sem caixa e cancelamento")


def test_interrupted_match(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host-interrupted"), spawn("client-interrupted")
        prepare_match(host, [client], effects=True, hazards=True)
        client.send("delay_grid_ack", milliseconds=9300)
        host.send("start")
        host.await_state(lambda s: s["phase"] == RACING and s.get("race", {}).get("rules", {}).get("items"),
                         "grade aguardando ACK")
        verify_teardown(host, effects=True, hazards=True, pickup_count=0)
        verify_teardown(client, effects=True, hazards=True, pickup_count=0)
        assert all(not s.get("race", {}).get("active") for peer in (host, client) for s in peer.history)

        start_match(host, [client], effects=True, hazards=True)
        wait_effect_grid(host, [client])
        for peer in (host, client):
            peer.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "uso liberado")
        collect(host, client, 0, "nitro", duration=12)
        client.send("use_item")
        slot(client, "")
        pickup_audio(client, 1)
        peers = (host, client)
        launch_hazard(host, client, peers, "oil_slick", location=(150, 1200))
        entity, _ = launch_hazard(host, host, peers, "raccoon_bag")
        collide(host, entity, [client.read()["race"]["local"]])
        consumed(peers, entity)
        overlay(client)
        if not is_online():
            client.send("shorten_enet_timeout")
        host.process.kill()
        host.process.wait(timeout=5)
        verify_teardown(client, effects=True, hazards=True, pickup_count=1,
                        timeout=45 if is_online() else 12)
    print("OK - timeout da grade e perda abrupta com Nitro, armadilha e overlay")


def verify_nitro(host, client):
    client_id = client.read()["race"]["local"]
    ids = ("1", client_id)
    for index, peer in enumerate((host, client)):
        collect(host, peer, index, "nitro")
    host.send("arrange_karts", poses={
        racer: [-288, y, pi / 2, items_now(host)["effects"][racer]["base_speed"], 0]
        for racer, y in zip(ids, (1200, 1080))
    })
    for peer in (host, client):
        drive(peer, "accelerate")
        peer.send("use_item")
        slot(peer, "")

    fast = effect(host, "1", lambda state: state["speed"] > state["base_speed"] * 1.08, "ganho de velocidade")
    assert fast["multiplier"] == 1.5 and 0 < fast["nitro_left"] <= 1.8
    for peer in (host, client):
        for racer in ids:
            active = effect(peer, racer, lambda state: state["nitro"] and state["visible_flames"], "chamas de Nitro")
            assert active["visible_flames"] == active["flames"]
            assert active["sim_nitro"] is (peer is host)
            assert active["events"][0]["event"] == NITRO_START and active["events"][0]["audio"]
        drive(peer)

    host.send("hold_effect", peer=1, event=NITRO_START)
    host.send("send_effect", peer=client_id)
    old = effect(host, "1", lambda state: 0.1 < state["nitro_left"] < 1.5, "efeito já em curso")
    collect(host, host, 2, "nitro")
    host.send("use_item")
    slot(host, "")
    renewed = effect(host, "1", lambda s: s["nitro_left"] > max(1.5, old["nitro_left"]), "duração renovada")
    assert renewed["multiplier"] == 1.5 and renewed["nitro_left"] <= 1.8
    assert renewed["flames"] == old["flames"] and renewed["revision"] == old["revision"]

    for peer in (host, client):
        for racer in ids:
            ended = effect(peer, racer, lambda s: not s["nitro"] and not s["visible_flames"], "fim do Nitro")
            assert count_event(ended, NITRO_START) == count_event(ended, NITRO_END) == 1
            assert ended["multiplier"] == 1.0 and ended["speed"] <= ended["base_speed"] + 0.1
    host.send("send_effect", peer=client_id)
    host.send("send_effect", peer=client_id, overrides={"0": -1, "3": 1000})
    host.send("send_effect", peer=client_id, overrides={"1": -1, "3": 1000})
    host.send("send_effect", peer=client_id, overrides={"2": -99, "3": 1000})
    host.send("send_effect", peer=client_id, overrides={"3": 1000, "5": -2})
    host.send("send_effect", peer=client_id, overrides={"3": 1000, "6": 99})
    # Publicação confiável no mesmo canal, depois de todos os pacotes acima.
    grant(host, client, "shiled", shield_sounds=True)
    state = items_now(client)["effects"]["1"]
    assert state["revision"] == 3 and count_event(state, NITRO_START) == 1 and not state["nitro"]
    grant(host, client, "")
    print("OK - Nitro simultâneo, ganho de velocidade, renovação sem duplicação e estados inválidos rejeitados")


def hit_shield(host, racer, absorbed):
    host.send("shield_hazard", peer=racer)
    assert items_now(host)["hazard"] is absorbed


def verify_shields(host, client, override=None):
    client_id = client.read()["race"]["local"]
    racer_ids = ("1", client_id)
    options = {"shield_sounds": True}
    if override is not None:
        options["duration"] = override
    collect(host, host, 3, "shiled", **options)
    collect(host, client, 4, "shiled", shield_sounds=True)
    for peer in (host, client):
        peer.send("use_item")
        slot(peer, "")
    for observer in (host, client):
        for racer in racer_ids:
            state = effect(observer, racer, lambda s: s["charges"] == 2 and s["shield_visible"], "escudo ativo")
            assert state["sim_charges"] == (2 if observer is host else 0)
            assert state["events"][-1]["audio"] == SHIELD_SOUNDS[SHIELD_START]
            if observer is host:
                assert state["shield_duration"] == (override if racer == "1" and override else 4.0)
            else:
                assert state["shield_left"] == 0
                assert not observer.state["race"]["karts"][racer]["physics"]

    for peer in (host, client):
        effect(peer, "1", lambda s: s["shield_animation"] == "loop", "escudo em loop")
    host.send("hold_effect", peer=1, event=SHIELD_START)
    host.send("send_effect", peer=client_id)
    hit_shield(host, "1", True)
    for peer in (host, client):
        blocked = effect(peer, "1", lambda s: s["charges"] == 1, "primeiro bloqueio")
        assert blocked["shield_animation"] == "loop" and blocked["shield_visible"]
        assert count_event(blocked, SHIELD_START) == 1
        assert blocked["events"][-1]["audio"] == SHIELD_SOUNDS[SHIELD_BLOCK]

    grant(host, host, "shiled", shield_sounds=True)
    host.send("use_item")
    slot(host, "")
    assert items_now(host)["effects"]["1"]["shield_left"] > 3.6
    for peer in (host, client):
        renewed = effect(peer, "1", lambda s: s["charges"] == 2, "renovação do escudo")
        assert count_event(renewed, SHIELD_START) == 2
    hit_shield(host, "1", True)
    hit_shield(host, "1", True)
    hit_shield(host, "1", False)
    for peer in (host, client):
        broken = effect(peer, "1", lambda s: s["charges"] == 0 and count_event(s, SHIELD_BREAK), "quebra do escudo")
        assert count_event(broken, SHIELD_BLOCK) == 2 and broken["events"][-1]["audio"] == SHIELD_SOUNDS[SHIELD_BREAK]
        effect(peer, "1", lambda s: not s["shield_visible"], "animação final concluída")
        expired = effect(peer, client_id, lambda s: s["charges"] == 0 and count_event(s, SHIELD_EXPIRE),
                         "expiração natural")
        assert expired["events"][-1]["audio"] == SHIELD_SOUNDS[SHIELD_EXPIRE]
        if peer is host:
            started, ended = (event["time"] for event in expired["events"] if
                              event["event"] in (SHIELD_START, SHIELD_EXPIRE))
            assert 3700 <= ended - started <= 4500
    hit_shield(host, client_id, False)
    print("OK - escudos do host e cliente, duas cargas, renovação, bloqueio, quebra, expiração e sons")


def test_effects(godot):
    with cluster(godot) as spawn:
        host, client, departing = [spawn(label) for label in ("host-effects", "client-effects", "departing-effects")]
        match = start_match(host, [client, departing], effects=True)
        wait_effect_grid(host, [client, departing])
        client_id = client.read()["race"]["local"]
        departing_id = departing.read()["race"]["local"]

        # Um cliente não pode publicar estados de efeito, nem consumir o slot de outro piloto.
        client.send("hold_effect", peer=1, event=NITRO_START)
        client.send("send_effect", peer=1, overrides={"3": 90, "4": True})
        raw_use(host, client, [match["room_id"] + 1, match["start_id"], 90, 1])
        assert effect_clean(items_now(host)["effects"]["1"])

        verify_nitro(host, client)
        verify_shields(host, client, override=3.0)

        for pilot in (client, departing):
            for item in ("nitro", "shiled"):
                grant(host, pilot, item, duration=15.0, shield_sounds=item == "shiled")
                pilot.send("use_item")
                slot(pilot, "")
        for peer in (host, client, departing):
            for racer in (client_id, departing_id):
                effect(peer, racer, lambda s: s["nitro"] and s["charges"] == 2, "dois efeitos simultâneos")
        host.send("hold_effect", peer=departing_id, event=SHIELD_START)
        departing.send("race_leave")
        verify_teardown(departing, effects=True)
        roster(host, [client])
        host.send("send_effect", peer=client_id, overrides={"3": 1000})
        for peer in (host, client):
            effect(peer, departing_id, lambda s: effect_clean(s) and s["revision"] == 0, "limpeza na desconexão")
            assert items_now(peer)["effects"][client_id]["charges"] == 2

        grant(host, host, "shiled", duration=15.0)
        host.send("use_item")
        slot(host, "")
        host.send("hold_effect", peer=client_id, event=SHIELD_START)
        checkpoint(host, int(client_id), 0)
        lap_sequence(host, [client], int(client_id), 3, [int(client_id)])
        host.send("send_effect", peer=client_id, overrides={"3": 1001})
        for peer in (host, client):
            cleaned = effect(peer, client_id, effect_clean, "efeitos removidos na chegada")
            assert cleaned["revision"] < 1001
            assert items_now(peer)["effects"]["1"]["charges"] == 2
        host.send("race_leave")
        for peer in (host, client):
            verify_teardown(peer, effects=True)

        fresh = start_match(host, [client], effects=True)
        assert fresh["room_id"] != match["room_id"]
        new_id = client.read()["race"]["local"]
        host.send("send_effect", peer=new_id, overrides={"2": int(new_id), "3": 1002})
        wait_effect_grid(host, [client])
        host.send("race_leave")
        for peer in (host, client):
            verify_teardown(peer, effects=True)
    print("OK - efeitos isolados na chegada, desconexão, encerramento e nova sessão")


def test_impaired_effects(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host-impaired-items"), spawn("client-impaired-items")
        with impaired_link(open_room(host, scene_timeout=12)) as (port, counts):
            start_match(host, [client], port=port, effects=True)
            wait_effect_grid(host, [client])
            racer = client.read()["race"]["local"]
            collect(host, client, 0, "nitro", duration=0.1)
            client.send("use_item")
            slot(client, "")
            for peer in (host, client):
                ended = effect(peer, racer, lambda s: count_event(s, NITRO_END) == 1, "Nitro curto sob perda")
                assert [e["event"] for e in ended["events"]] == [NITRO_START, NITRO_END]
                assert ended["events"][0]["audio"] and not ended["nitro"]
            verify_shields(host, client)
            assert counts["dropped"] > 10 and counts["sent"] > 100, counts
            print(f"OK - efeitos a 45–75 ms por sentido e 12% de perda: {counts}")
            client.send("race_leave")
            verify_teardown(client, effects=True)
            host.send("race_leave")
            verify_teardown(host, effects=True)


def hazard_state(peer, predicate, description):
    return item_state(peer, lambda items: bool(hazards := items["hazards"])
                      and predicate(hazards), description)["hazards"]


def launch_hazard(host, pilot, observers, item, *, moving=True, location=(-288, 1200)):
    pilot.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "contagem liberou o uso")
    pilot_id = pilot.read()["race"]["local"]
    prior = items_now(host)["hazards"]["sequence"]
    poses = {racer: [-288, 1090 - 85 * i, pi / 2, 0, 0]
             for i, racer in enumerate(host.read()["race"]["karts"]) if int(racer) > 0}
    poses[pilot_id] = [*location, pi / 2, 170 if moving else 0, 0]
    grant(host, pilot, item)
    host.send("arrange_karts", poses=poses, clear_effects=False)
    pilot.send("use_item")
    slot(pilot, "")
    official_state = hazard_state(host, lambda state: any(
        int(entity) > prior and spawned["owner"] == int(pilot_id) and spawned["item"] == item
        for entity, spawned in state["entities"].items()
    ), f"criação de {item}")
    entity, official = next((entity, spawned) for entity, spawned in official_state["entities"].items()
                            if int(entity) > prior and spawned["owner"] == int(pilot_id) and spawned["item"] == item)
    states = [official_state, *(hazard_state(peer, lambda s: entity in s["entities"], f"criação de {item}")
                                for peer in observers[1:])]
    assert abs(official["rotation"] - pi / 2) < 0.001
    assert dist(official["position"], official["expected_position"]) < 0.01
    for state, peer in zip(states, observers):
        instance = state["entities"][entity]
        assert instance["item"] == item and instance["owner"] == int(pilot_id)
        assert instance["monitoring"] is (peer is host)
        assert instance["processing"] is (peer is host) and instance["visible"]
        assert dist(instance["position"], official["position"]) < 0.01
        assert abs(instance["rotation"] - official["rotation"]) < 0.001
    return entity, official


def collide(host, entity, victims, *, velocity=0):
    offsets = {victim: [i * 18, 0, pi / 2, velocity, 0] for i, victim in enumerate(victims)}
    host.send("hazard_pose", entity=entity, offsets=offsets)


def consumed(peers, entity):
    return [hazard_state(peer, lambda s: s["sequence"] > int(entity) and entity not in s["entities"],
                         "consumo da armadilha") for peer in peers]


def overlay(peer, visible=True, animation="cling_active"):
    return hazard_state(peer, lambda s: s["overlay"]["visible"] is visible
                        and (not visible or s["overlay"]["animation"] == animation),
                        f"overlay {animation if visible else 'limpo'}")["overlay"]


def packet(sender, peer, match, revision, event, payload, **context):
    sender.send("send_hazard_event", peer=peer, room=context.get("room", match["room_id"]),
                start=context.get("start", match["start_id"]), revision=revision,
                event=event, payload=payload)


def check_splash(peers, before):
    splashes = [hazard_state(peer, lambda s: len(s["splashes"]) > count, "respingo replicado")["splashes"]
                for peer, count in zip(peers, before)]
    for observed, count in zip(splashes, before):
        assert len(observed) == count + 1 and observed[-1]["emitting"]
        assert dist(observed[-1]["position"], splashes[0][-1]["position"]) < 0.01
        assert abs(observed[-1]["angle"] - splashes[0][-1]["angle"]) < 0.001


def splash_counts(peers):
    return [len(items_now(peer)["hazards"]["splashes"]) for peer in peers]


def verify_hazard_shield(host, client, peers, output=None, shield_ready=False):
    racer = client.read()["race"]["local"]
    if not shield_ready:
        grant(host, client, "shiled", duration=12, shield_sounds=True)
        client.send("use_item")
        slot(client, "")
    for peer in peers:
        effect(peer, racer, lambda s: s["charges"] == 2, "duas cargas antes do impacto")
    for item, charges, event in (("oil_slick", 1, SHIELD_BLOCK), ("raccoon_bag", 0, SHIELD_BREAK)):
        counts = splash_counts(peers)
        entity, _ = launch_hazard(host, host, peers, item)
        collide(host, entity, [racer])
        consumed(peers, entity)
        for peer in peers:
            blocked = effect(peer, racer, lambda s: s["charges"] == charges and count_event(s, event) == 1,
                             "escudo absorveu a armadilha")
            assert blocked["events"][-1]["audio"] == SHIELD_SOUNDS[event]
            observed = items_now(peer)["hazards"]
            assert not observed["oil"][racer]["active"] and not observed["overlay"]["visible"]
        if item == "oil_slick":
            check_splash(peers, counts)
            if output:
                capture(client, output, "escudo-bloqueia-oleo")


def verify_selective_oil_cleanup(host, client, peers):
    racer = client.read()["race"]["local"]
    entity, _ = launch_hazard(host, host, peers, "oil_slick")
    collide(host, entity, [racer])
    consumed(peers, entity)
    hazard_state(host, lambda s: s["oil"][racer]["active"], "óleo ativo antes do escudo")
    grant(host, client, "shiled", duration=12, shield_sounds=True)
    client.send("use_item")
    slot(client, "")
    hazard_state(host, lambda s: not s["oil"][racer]["active"], "escudo removeu o óleo")
    assert items_now(host)["effects"][racer]["sim_nitro"]


def verify_oil(host, client, peers, output=None):
    racer = client.read()["race"]["local"]
    counts = splash_counts(peers)
    entity, deployment = launch_hazard(host, host, peers, "oil_slick")
    if output:
        host.send("hazard_pose", entity=entity, offsets={racer: [-95, 0, pi / 2, 0, 0]})
        client.await_state(lambda s: 80 < dist(s["race"]["karts"][racer]["position"],
                                              deployment["position"]) < 110, "óleo visível à frente do kart")
        capture(client, output, "oleo-do-host-no-cliente")
    grant(host, client, "nitro", duration=12)
    client.send("use_item")
    slot(client, "")
    collide(host, entity, [racer], velocity=145)
    consumed(peers, entity)
    check_splash(peers, counts)
    state = host.await_state(
        lambda s: s["race"]["rules"]["items"]["hazards"]["oil"][racer]["active"]
        and abs(s["race"]["karts"][racer]["rotation"] - pi / 2) > 0.25, "giro físico por óleo",
    )
    assert state["race"]["rules"]["items"]["effects"][racer]["sim_nitro"]
    client.await_state(lambda s: abs(s["race"]["karts"][racer]["rotation"] - pi / 2) > 0.25
                       and s["race"]["karts"][racer]["samples"] > 0, "rotação no snapshot do cliente")
    if output:
        capture(client, output, "derrapagem-e-respingo")
    assert not items_now(client)["hazards"]["oil"][racer]["events"]
    hazard_state(host, lambda s: s["oil"][racer]["events"][-2:] == [True, False], "fim natural do óleo")
    assert items_now(host)["effects"][racer]["sim_nitro"]

    entity, _ = launch_hazard(host, client, peers, "oil_slick")
    collide(host, entity, ["1"], velocity=120)
    consumed(peers, entity)
    hazard_state(host, lambda s: s["oil"]["1"]["active"], "óleo do cliente atingiu o host")
    hazard_state(host, lambda s: s["oil"]["1"]["events"][-2:] == [True, False], "host voltou a dirigir")


def verify_bag(host, client, peers, match, output=None, full=True):
    client_id = client.read()["race"]["local"]
    entity, deployment = launch_hazard(host, host, peers, "raccoon_bag")
    collide(host, entity, [client_id])
    states = consumed(peers, entity)
    first = overlay(client)
    assert first["blur"] and first["scale"] == 8.0
    assert first["stream"] == SHIELD_SOUNDS[SHIELD_BLOCK]
    assert all(not state["overlay"]["visible"] for peer, state in zip(peers, states) if peer is not client)
    if output:
        capture(client, output, "guaxinim-na-vitima")
        capture(host, output, "guaxinim-ausente-no-observador")
    if full:
        sleep(0.4)
        earlier = overlay(client)["hold"]
        packet(host, int(client_id), match, int(entity), HAZARD_SPAWN,
               ["raccoon_bag", 1, deployment["position"], deployment["rotation"]])
        packet(host, int(client_id), match, int(entity) + 1, HAZARD_IMPACT,
               [int(entity), int(client_id), APPLIED, deployment["position"], deployment["rotation"]])
        collect(host, client, 0, "nitro", duration=12)
        assert overlay(client)["hold"] < earlier and entity not in items_now(client)["hazards"]["entities"]
        client.send("use_item")
        slot(client, "")
        assert overlay(client)["visible"]
        effect(client, client_id, lambda s: s["nitro"], "Nitro durante o Guaxinim")

        renewed, _ = launch_hazard(host, host, peers, "raccoon_bag")
        collide(host, renewed, [client_id])
        consumed(peers, renewed)
        assert overlay(client)["hold"] > earlier
        leaving = overlay(client, animation="slide_out")
        assert not leaving["blur"] and leaving["hold"] <= 0 and leaving["tween"]
    assert not overlay(client, False)["tween"]

    entity, deployment = launch_hazard(host, client, peers, "raccoon_bag")
    collide(host, entity, ["1"])
    consumed(peers, entity)
    assert overlay(host)["blur"]
    assert all(not items_now(peer)["hazards"]["overlay"]["visible"] for peer in peers[1:])
    grant(host, host, "shiled", shield_sounds=True)
    host.send("use_item")
    slot(host, "")
    assert not overlay(host, False)["tween"]

    entity, deployment = launch_hazard(host, host, peers, "raccoon_bag")
    collide(host, entity, [client_id])
    consumed(peers, entity)
    overlay(client)
    grant(host, client, "shiled", shield_sounds=True)
    client.send("use_item")
    slot(client, "")
    cleared = overlay(client, False)
    assert not cleared["blur"] and not cleared["audio"] and not cleared["tween"]
    packet(host, int(client_id), match, int(entity) + 1, HAZARD_IMPACT,
           [int(entity), int(client_id), APPLIED, deployment["position"], deployment["rotation"]])
    grant(host, client, "")
    assert not items_now(client)["hazards"]["overlay"]["visible"]


def verify_hazard_validation(host, client, third, match):
    peers = (host, client, third)
    client_id, third_id = (peer.read()["race"]["local"] for peer in peers[1:])
    prior = items_now(host)["hazards"]["sequence"]
    example = ["raccoon_bag", 1, [-300, 1200], 0.0]
    for event, payload, context in (
        (HAZARD_SPAWN, example, {"room": match["room_id"] + 1}),
        (HAZARD_SPAWN, example, {"start": match["start_id"] + 1}),
        (HAZARD_SPAWN, ["nitro", *example[1:]], {}),
        (HAZARD_SPAWN, [example[0], -72, *example[2:]], {}),
        (HAZARD_SPAWN, [*example[:2], "nan", 0.0], {}),
        (HAZARD_SPAWN, [*example[:3], 800.0], {}),
        (HAZARD_IMPACT, [999, int(client_id), APPLIED, example[2], 0.0], {}),
    ):
        packet(host, int(client_id), match, prior + 1, event, payload, **context)
    grant(host, client, "oil_slick")
    assert items_now(client)["hazards"]["sequence"] == prior
    request = [match["room_id"], match["start_id"], items_now(client)["sent_use"] + 1,
               items_now(client)["local_grant"]]
    # O cliente tenta publicar o lançamento e o impacto de um Guaxinim em outra HUD.
    packet(client, int(third_id), match, prior + 1, HAZARD_SPAWN, example)
    packet(client, int(third_id), match, prior + 2, HAZARD_IMPACT,
           [prior + 1, int(third_id), APPLIED, example[2], 0.0])
    grant(host, third, "nitro")
    assert items_now(third)["hazards"]["sequence"] == prior
    assert not items_now(third)["hazards"]["overlay"]["visible"]
    host.send("arrange_karts", poses={
        "1": [-288, 1005, pi / 2, 0, 0],
        client_id: [-288, 1200, pi / 2, 190, 0],
        third_id: [-288, 920, pi / 2, 0, 0],
    })
    client.send("use_item")
    slot(client, "")
    raw_use(host, client, request, request)
    entity = str(prior + 1)
    for peer in peers:
        hazard_state(peer, lambda s: s["sequence"] == prior + 1 and entity in s["entities"],
                     "um lançamento para o comando duplicado")
    counts = splash_counts(peers)
    collide(host, entity, ["1", third_id])
    consumed(peers, entity)
    check_splash(peers, counts)
    history = items_now(host)["hazards"]["oil"]
    assert sum(history[racer]["events"].count(True) for racer in ("1", third_id)) == 1
    print("OK - validação de eventos, autoridade do host, criação e consumo únicos")


def verify_hazard_lifecycle(host, client, third, match, port):
    peers = (host, client, third)
    client_id, gone = (peer.read()["race"]["local"] for peer in peers[1:])
    abandoned, _ = launch_hazard(host, third, peers, "oil_slick", location=(150, 1200))
    target, _ = launch_hazard(host, host, peers, "raccoon_bag")
    collide(host, target, [gone])
    consumed(peers, target)
    overlay(third)
    third.send("race_leave")
    verify_teardown(third, effects=True, hazards=True)
    roster(host, [client])
    collide(host, abandoned, [gone])
    third.send("join", port=port, name="Entrada tardia", connection_timeout=1.5)
    assert_offline(third)
    for peer in (host, client):
        state = hazard_state(peer, lambda s: abandoned in s["entities"], "óleo do proprietário que saiu")
        assert state["entities"][abandoned]["owner"] == int(gone)
    effect(host, client_id, lambda s: s["charges"] == 0, "escudo do cliente expirou")
    collide(host, abandoned, [client_id])
    consumed((host, client), abandoned)
    hazard_state(host, lambda s: s["oil"][client_id]["active"], "óleo do proprietário desconectado")
    hazard_state(host, lambda s: not s["oil"][client_id]["active"], "fim do óleo anterior")

    remaining, _ = launch_hazard(host, host, (host, client), "raccoon_bag", location=(150, 1200))
    checkpoint(host, 1, 0)
    lap_sequence(host, [client], 1, 2, [])
    for index in range(1, host.read()["race"]["rules"]["checkpoints"]):
        checkpoint(host, 1, index)
    oil, _ = launch_hazard(host, client, (host, client), "oil_slick")
    effect(host, "1", lambda s: s["charges"] == 0, "escudo do host expirou")
    collide(host, oil, ["1"])
    consumed((host, client), oil)
    hazard_state(host, lambda s: s["oil"]["1"]["active"], "óleo antes da chegada")
    checkpoint(host, 1, 0)
    host.await_state(lambda s: s["race"]["rules"]["state"]["finished"] == [1], "chegada do host")
    assert not items_now(host)["hazards"]["oil"]["1"]["active"]
    collide(host, remaining, ["1"])
    sleep(0.2)
    for peer in (host, client):
        assert remaining in items_now(peer)["hazards"]["entities"]

    checkpoint(host, int(client_id), 0)
    lap_sequence(host, [client], int(client_id), 3, [1, int(client_id)])
    for peer in (host, client):
        state = hazard_state(peer, lambda s: s["closed"] and s["pending_fx"] == 0, "fim da corrida")
        assert not state["entities"] and not state["overlay"]["visible"]
    host.send("race_exit")
    for peer in (host, client):
        verify_teardown(peer, effects=True, hazards=True)

    second = start_match(host, [client], effects=True, hazards=True)
    assert second["room_id"] != match["room_id"]
    wait_effect_grid(host, [client])
    new_client_id = int(client.read()["race"]["local"])
    packet(host, new_client_id, match, 2, HAZARD_SPAWN, ["oil_slick", 1, [-300, 1200], 0.0])
    counts = splash_counts((host, client))
    host.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "contagem da nova corrida")
    grant(host, host, "oil_slick")
    host.send("arrange_karts", poses={
        "1": [-288, 1200, pi / 2, 170, 0],
        str(new_client_id): [-288, 1005, pi / 2, 0, 0],
    })
    host.send("use_item")
    entity = "2"
    hazard_state(host, lambda s: entity in s["entities"], "óleo lançado na nova corrida")
    collide(host, entity, [str(new_client_id)])
    for state in consumed((host, client), entity):
        assert state["sequence"] == 3 and not state["entities"]
    check_splash((host, client), counts)
    hazard_state(host, lambda s: s["pending_fx"] > 0, "partículas pendentes ao sair")
    host.send("race_leave")
    for peer in (host, client):
        verify_teardown(peer, effects=True, hazards=True)
    print("OK - proprietário e vítima desconectados, chegadas, encerramento com respingo e nova sessão")


def test_hazards(godot, impaired=False, output=None):
    with cluster(godot, graphical=output is not None) as spawn:
        host, client = spawn("host-hazards"), spawn("client-hazards")
        full = not impaired and output is None
        clients = (client, spawn("third-hazards")) if full else (client,)
        peers = (host, *clients)
        port = open_room(host, scene_timeout=12)
        link = impaired_link(port) if impaired else nullcontext((port, None))
        with link as (port, counts):
            match = start_match(host, clients, port=port, effects=True, hazards=True)
            wait_effect_grid(host, clients)
            for peer in peers:
                peer.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "HUD liberou os itens")
                initial = hazard_state(peer, lambda s: s["sequence"] == 1, "estado inicial vazio")
                assert not initial["entities"] and not initial["overlay"]["visible"]
            host.send("hazard_container_transform")
            if full:
                verify_hazard_validation(host, client, clients[1], match)
                hazard_state(host, lambda s: not any(oil["active"] for oil in s["oil"].values()),
                             "fim do óleo da disputa")
                entity, _ = launch_hazard(host, host, peers, "oil_slick", moving=False)
                protected = hazard_state(host, lambda s: entity in s["entities"]
                                         and 0.06 < s["entities"][entity]["age"] < 0.35, "imunidade do dono")
                assert not protected["oil"]["1"]["active"]
                consumed(peers, entity)
                hazard_state(host, lambda s: s["oil"]["1"]["active"], "dono atingido após imunidade")
                hazard_state(host, lambda s: not s["oil"]["1"]["active"], "fim do óleo do dono")
            verify_oil(host, client, peers, output)
            if full:
                verify_selective_oil_cleanup(host, client, peers)
            verify_hazard_shield(host, client, peers, output, shield_ready=full)
            for peer in peers:
                effect(peer, client.read()["race"]["local"], lambda s: s["charges"] == 0, "escudo sem cargas")
            verify_bag(host, client, peers, match, output, full)
            if full:
                verify_hazard_lifecycle(host, client, clients[1], match, port)
            else:
                host.send("race_leave")
                for peer in peers:
                    verify_teardown(peer, effects=True, hazards=True)
                    if output:
                        capture(peer, output, f"limpeza-{peer.label}")
            if impaired:
                assert counts["dropped"] > 10 and counts["sent"] > 100, counts
                print(f"OK - óleo e Guaxinim com 45–75 ms por sentido e 12% de perda: {counts}")
    print("OK - óleo, Guaxinim, escudo, HUD, transformações oficiais e limpeza")


def simultaneous_pickups(host, hands, first_box):
    placements = {}
    for box, (pilot, item) in enumerate(hands, first_box):
        racer = pilot.read()["race"]["local"]
        duration = {"duration": 24} if item in ("nitro", "shiled") else {}
        host.send("item_grant", box=box, id=item, **duration)
        placements[racer] = [0, 0, box]
    pose(host, first_box, placements)
    for box, (pilot, item) in enumerate(hands, first_box):
        box_state(host, box, False)
        box_state(pilot, box, False)
        slot(pilot, item)


def stage_for_items(host, hands, offset=0):
    poses = {racer: [-288, 1080 - 90 * index, pi / 2, 0, 0]
             for index, racer in enumerate(host.read()["race"]["karts"]) if int(racer) > 0}
    for pilot, item in hands:
        if item in ("oil_slick", "raccoon_bag"):
            # O kart com Nitro parte à frente do saco para não acertá-lo antes do teste de colisão.
            x = 150 if item == "oil_slick" else -288
            poses[pilot.read()["race"]["local"]] = [x, 1200 + offset, pi / 2, 170, 0]
    host.send("arrange_karts", poses=poses, clear_effects=False)


def use_wave(host, hands, offset=0):
    stage_for_items(host, hands, offset)
    for pilot, _ in hands:
        pilot.send("use_item")
    for pilot, _ in hands:
        slot(pilot, "")


def verify_active_mix(peers, nitro, shields):
    for peer in peers:
        for racer in nitro:
            effect(peer, racer, lambda s: s["nitro"] and s["visible_flames"], "Nitro simultâneo")
        for racer in shields:
            effect(peer, racer, lambda s: s["charges"] == 2 and s["shield_visible"], "escudo simultâneo")
        state = hazard_state(peer, lambda s: {"oil_slick", "raccoon_bag"}
                             <= {entity["item"] for entity in s["entities"].values()}, "quatro itens ativos")
        assert len(state["entities"]) == 2
        assert all(entity["monitoring"] is (peer is peers[0]) for entity in state["entities"].values())


def complete_race(host, clients, order, leave_finished=False):
    remaining = list(clients)
    results = []
    for racer in order:
        pilot = next(peer for peer in (host, *remaining) if peer.read()["race"]["local"] == racer)
        # Os checkpoints podem cruzar caixas da pista. A chegada deve limpar o slot também.
        grant(host, pilot, "nitro")
        checkpoint(host, int(racer), 0)
        results.append(int(racer))
        lap_sequence(host, remaining, int(racer), 3, results)
        if leave_finished and len(results) == 1:
            departing = next(peer for peer in remaining if peer.read()["race"]["local"] == racer)
            departing.await_state(lambda s: s["race"]["rules"]["results"], "resultado parcial do finalista")
            departing.send("race_exit")
            verify_teardown(departing, effects=True, hazards=True, pickup_count=1)
            remaining.remove(departing)
            roster(host, remaining)
    for peer in (host, *remaining):
        item_state(peer, lambda s: s["closed"] and s["respawns"] == 0 and not s["local_item"],
                   "itens encerrados após classificação")
        cleared = hazard_state(peer, lambda s: s["closed"], "armadilhas encerradas")
        assert not cleared["entities"] and not cleared["pending_fx"] and not cleared["overlay"]["visible"]
        assert peer.read()["race"]["rules"]["state"]["finished"] == results
    host.send("race_exit")
    return remaining


def test_parallel_items(godot, human_count=6, *, delay=None, loss=None, impair_after_start=False):
    volume_errors = []
    with cluster(godot) as spawn:
        peers = [spawn(f"parallel-{i}") for i in range(human_count)]
        host, client, *others = peers
        port = open_room(host, scene_timeout=12)
        enabled = Event() if impair_after_start else None
        if delay is not None:
            link = impaired_link(port, delay=delay, loss=loss, enabled=enabled)
        else:
            link = nullcontext((port, None))
        with link as (join_port, counts):
            if human_count == 3:
                host.send("fill_ai", value=True)
                assert not host.read()["started_allowed"]
                host.send("start")
                assert not host.read()["started_allowed"] and len(host.read()["snapshot"]["players"]) == 1
            match = start_match(host, peers[1:], fill=human_count == 3, port=join_port,
                                effects=True, hazards=True)
            wait_effect_grid(host, peers[1:])
            for peer in peers:
                peer.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "uso liberado")
                assert not items_now(peer)["legacy_overlay_rpc"]
            if enabled is not None:
                enabled.set()
            ids = [peer.read()["race"]["local"] for peer in peers]
            multi = len(peers) == 6
            if multi:
                hands = list(zip(peers, ("nitro", "shiled", "oil_slick", "raccoon_bag", "nitro", "shiled")))
                simultaneous_pickups(host, hands, 0)
                use_wave(host, hands)
                nitro, shields = (ids[0], ids[4]), (ids[1], ids[5])
            else:
                buffs = [(host, "nitro"), (client, "shiled")]
                traps = [(host, "oil_slick"), (client, "raccoon_bag")]
                simultaneous_pickups(host, buffs, 0)
                use_wave(host, buffs)
                simultaneous_pickups(host, traps, 2)
                delayed_use = [match["room_id"], match["start_id"], items_now(client)["sent_use"] + 1,
                               items_now(client)["local_grant"]]
                use_wave(host, traps)
                nitro, shields = (ids[0],), (ids[1],)
                raw_use(host, client, delayed_use)
            verify_active_mix(peers, nitro, shields)
            audio_counts = [1] * len(peers) if multi else [2, 2, *([0] * len(others))]
            for peer, count in zip(peers, audio_counts):
                pickup_audio(peer, count, volume_errors=volume_errors)
            hazards = items_now(host)["hazards"]["entities"]
            oil = next(entity for entity, state in hazards.items() if state["item"] == "oil_slick")
            bag = next(entity for entity, state in hazards.items() if state["item"] == "raccoon_bag")
            client.send("watch_menu")
            tap(client, "Escape")
            client.await_state(lambda s: s["race"]["rules"]["menu"]["open"], "menu com efeitos")
            collide(host, oil, [ids[0]], velocity=160)
            hazard_state(host, lambda s: True in s["oil"][ids[0]]["events"], "derrapagem durante Nitro")
            consumed(peers, oil)
            collide(host, bag, [ids[0]])
            overlay(host)
            consumed(peers, bag)
            for peer in peers[1:]:
                overlay(peer, False)
            tap(client, "Escape")

            if multi:
                second, _ = launch_hazard(host, others[1], peers, "raccoon_bag")
                collide(host, second, [ids[2]])
                consumed(peers, second)
                overlay(others[0])
                overlay(host)
                overlay(client, False)
            if multi or delay is not None:
                order = [ids[2], *ids[:2], *ids[3:]] if multi else ids
                remaining = complete_race(host, peers[1:], order, leave_finished=multi)
            else:
                host.send("race_leave")
                remaining = peers[1:]
            # Com perda do aviso de encerramento, o cliente sai pelo timeout do ENet.
            shutdown_timeout = 65 if counts is not None else 12
            for peer in (host, *remaining):
                verify_teardown(peer, effects=True, hazards=True, pickup_count=audio_counts[peers.index(peer)],
                                timeout=shutdown_timeout)
            if counts is not None:
                assert counts["dropped"] > 10 and counts["sent"] > 100, counts
                timing = "após a largada" if impair_after_start else "desde a admissão"
                print(f"OK - quatro itens em {delay[0]*1000:.0f}–{delay[1]*1000:.0f} ms, "
                      f"perda {loss:.0%} {timing}, classificação {ids}, proxy {counts}")
            else:
                print(f"OK - grade de seis com {human_count} humanos, quatro itens concorrentes "
                      f"e áudio individual {audio_counts}")
    assert not volume_errors, volume_errors


def resource_sample(peer):
    peer.send("sample_resources")
    return peer.state["resources"]


def test_item_load(godot):
    with cluster(godot) as spawn:
        host, client = spawn("host-load"), spawn("client-load")
        peers = (host, client)
        post_match = []
        for match_index in range(2):
            start_match(host, [client], effects=True, hazards=True)
            wait_effect_grid(host, [client])
            for peer in peers:
                peer.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "uso liberado")
            host_id, client_id = (peer.read()["race"]["local"] for peer in peers)
            idle = [resource_sample(peer) for peer in peers]
            initial = items_now(host)
            collected = 0
            used = 0
            retained = set()
            samples = [[], []]
            started = monotonic()
            rounds = 10
            buffs = [(host, "nitro"), (client, "shiled")]
            traps = [(host, "oil_slick"), (client, "raccoon_bag")]
            for round_index in range(rounds):
                before = items_now(host)["hazards"]["sequence"]
                first_box = 4 * (round_index % 2)
                for box in range(first_box, first_box + 4):
                    box_state(host, box, True)
                simultaneous_pickups(host, buffs, first_box)
                use_wave(host, buffs)
                effect(host, host_id, lambda s: s["nitro"], "Nitro renovado")
                effect(client, client_id, lambda s: s["charges"] == 2, "escudo renovado")
                simultaneous_pickups(host, traps, first_box + 2)
                use_wave(host, traps, offset=240 * round_index)
                spawned = hazard_state(host, lambda s: s["sequence"] == before + 2, "duas novas armadilhas")
                spawned = {state["item"]: entity for entity, state in spawned["entities"].items()
                           if int(entity) > before}
                oil, bag = spawned["oil_slick"], spawned["raccoon_bag"]
                collected += 4
                used += 4
                if round_index % 3 == 0:
                    retained.add(oil)
                else:
                    collide(host, oil, [client_id], velocity=140)
                    consumed(peers, oil)
                collide(host, bag, [host_id])
                consumed(peers, bag)
                overlay(host)
                overlay(client, False)
                for index, peer in enumerate(peers):
                    samples[index].append(resource_sample(peer))
                    pickup_audio(peer, collected // 2)
                if round_index != rounds - 1:
                    overlay(host, False)

            live = [hazard_state(peer, lambda s: set(s["entities"]) == retained, "armadilhas retidas")
                    for peer in peers]
            final = items_now(host)
            elapsed = monotonic() - started
            assert len(retained) == 4 and not live[1]["overlay"]["visible"]
            if match_index == 0:
                complete_race(host, [client], [host_id, client_id])
            else:
                host.send("race_leave")
            for peer in peers:
                verify_teardown(peer, effects=True, hazards=True, pickup_count=collected // 2)
                assert "flushing queries" not in peer.log.read_text(encoding="utf-8", errors="replace")
            after = [resource_sample(peer) for peer in peers]
            post_match.append(after)
            peaks = [{name: max(sample[name] for sample in group) for name in group[0]} for group in samples]
            state_publications = final["sequence"] - initial["sequence"]
            hazard_publications = final["hazards"]["sequence"] - initial["hazards"]["sequence"]
            print(f"Carga {match_index + 1}: {elapsed:.1f} s, {collected} coletas, {used} usos, "
                  f"{len(retained)} entidades ainda ativas, {2 * rounds - len(retained)} consumidas, "
                  f"{state_publications} estados e {hazard_publications} eventos de pista "
                  f"({(state_publications + hazard_publications) / elapsed:.2f} publicações/s)")
            print(f"  Host/cliente, início: {idle}, máximos amostrados: {peaks}, após descarte: {after}")
        assert [[state["nodes"], state["orphans"]] for state in post_match[0]] == [
            [state["nodes"], state["orphans"]] for state in post_match[1]
        ], post_match
    print("OK - duas partidas com carga de itens e contagem de nós estabilizada após descarte")


def test_graphical_effects(godot, output):
    output.mkdir(parents=True, exist_ok=True)
    with cluster(godot, graphical=True) as spawn:
        host, client = spawn("host-graphical-items"), spawn("client-graphical-items")
        start_match(host, [client], effects=True)
        wait_effect_grid(host, [client])
        for peer in (host, client):
            peer.await_state(lambda s: s["race"]["rules"]["countdown"] == "", "HUD após a largada")
        for peer in (host, client):
            for item in ("shiled", "nitro"):
                grant(host, peer, item, duration=15)
                peer.send("use_item")
                slot(peer, "")
        for peer in (host, client):
            for racer in peer.read()["race"]["karts"]:
                effect(peer, racer, lambda s: s["shield_animation"] == "loop" and s["visible_flames"],
                       "escudo e chamas renderizados")
            assert peer.state["race"]["display"] != "headless"
            capture(peer, output, peer.label)
        host.send("race_leave")
        for peer in (host, client):
            verify_teardown(peer, effects=True)
    print("OK - capturas de Nitro e escudo em duas janelas do jogo")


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
        after_respawn = peer.await_state(
            lambda s: (box := s["single_race"]["items"]["box"])["available"]
            and box["visible"] and box["monitoring"], "respawn single-player",
        )["single_race"]["items"]
        verify_pickup_sound(after_respawn["pickup_audio"], 1, spatial=True)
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
    parser.add_argument("--captures", type=Path, help="executa em janelas reais e salva host e cliente")
    parser.add_argument("--suite", choices=("all", "robustez", "carga", "audio", "severo", "integracao"), default="all")
    add_transport_option(parser)
    args = parser.parse_args()
    environ["PBR_TEST_TRANSPORT"] = args.transport
    if is_online() and args.suite == "severo":
        parser.error("O proxy de datagramas UDP pertence à suíte ENet.")
    with TemporaryDirectory(prefix="pbr-items-settings-") as temp, patch.dict(
            environ, PIXEL_BROS_TEST_SETTINGS=str(Path(temp) / "settings.cfg")):
        if args.captures is not None:
            test_graphical_effects(args.godot, args.captures)
            test_hazards(args.godot, output=args.captures)
        elif args.suite == "integracao":
            scenarios = (test_lan, test_lan_ai, test_authoritative_use, test_effects, test_hazards,
                         test_parallel_items, test_pickup_audio)
            suite = TestSuite(
                FunctionTestCase(lambda test=test: test(args.godot), description=test.__name__)
                for test in scenarios
            )
            if not TextTestRunner(verbosity=2).run(suite).wasSuccessful():
                raise SystemExit(1)
        elif args.suite == "all":
            test_lan(args.godot)
            test_pickup_audio(args.godot)
            test_lan_ai(args.godot)
            test_authoritative_use(args.godot)
            test_effects(args.godot)
            test_hazards(args.godot)
            if not is_online():
                test_impaired_effects(args.godot)
                test_hazards(args.godot, impaired=True)
            test_single_player(args.godot)
        elif args.suite == "audio":
            test_pickup_audio(args.godot)
            test_single_player(args.godot)
        if args.captures is None and args.suite in ("all", "robustez"):
            test_interrupted_match(args.godot)
            test_parallel_items(args.godot)
            test_parallel_items(args.godot, human_count=3)
            if not is_online():
                test_parallel_items(args.godot, human_count=2, delay=(0.045, 0.075), loss=0.12)
        if args.captures is None and args.suite == "severo":
            test_parallel_items(args.godot, human_count=2, delay=(0.080, 0.120), loss=0.20,
                                impair_after_start=True)
        if args.captures is None and args.suite in ("all", "carga"):
            test_item_load(args.godot)
