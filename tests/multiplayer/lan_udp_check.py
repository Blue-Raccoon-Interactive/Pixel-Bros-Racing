"""Diagnóstico de rede UDP entre dois computadores (issue #55).

Não usa o Godot nem o jogo: serve para separar problemas de rede (firewall,
isolamento de dispositivos, IP errado) de problemas do jogo antes da validação física.

Uso (feche o jogo e qualquer sala antes: a porta não pode estar em uso):

  python lan_udp_check.py info
  python lan_udp_check.py server --port 7000            # no computador que será o host
  python lan_udp_check.py client --host 192.168.0.10 --port 7000 --count 50   # no outro

Interpretação do cliente:
  - Respostas completas        -> a rede e o firewall permitem UDP nessa porta.
  - Nenhuma resposta (silêncio) -> firewall do host/cliente ou isolamento de dispositivos (rede de convidados/AP).
  - "Conexão recusada"          -> houve indicação de porta inacessível, possivelmente via ICMP;
                                  isso não garante que o host foi alcançado como máquina nem toda a conectividade.
"""

import argparse
import math
import socket
import statistics
import sys
import time

MAGIC = b"PBR-UDP-CHECK"


def finite_float(value):
    try:
        parsed = float(value)
    except (TypeError, ValueError):
        raise argparse.ArgumentTypeError("deve ser um número")
    if not math.isfinite(parsed):
        raise argparse.ArgumentTypeError("deve ser finito (não nan nem inf)")
    return parsed


def local_ipv4s():
    """IPv4 provável da LAN (rota padrão) e os demais endereços do nome da máquina."""
    primary = None
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        # Em UDP, connect() só escolhe a rota; nenhum pacote é enviado.
        probe.connect(("10.255.255.255", 1))
        primary = probe.getsockname()[0]
    except OSError:
        pass
    finally:
        probe.close()
    others = set()
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            others.add(info[4][0])
    except OSError:
        pass
    others.discard(primary)
    return primary, sorted(others)


def command_info(_args):
    primary, others = local_ipv4s()
    print("IPv4 provável do adaptador conectado à LAN:", primary or "não detectado")
    if others:
        print("Outros endereços deste computador:", ", ".join(others))
    print("Para listar todos os adaptadores: 'ipconfig' (Windows) ou 'ip -4 addr' (Linux).")
    print("Endereços 127.x.x.x e 169.254.x.x não servem para jogar entre computadores.")
    return 0


def command_server(args):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.bind(("0.0.0.0", args.port))
    except OSError as error:
        print(f"ERRO: não foi possível abrir a porta UDP {args.port}: {error}")
        print("Feche o jogo/sala que a esteja usando ou escolha outra porta.")
        return 2
    sock.settimeout(0.5)
    primary, _ = local_ipv4s()
    print(f"Escutando UDP {args.port}. Informe ao cliente o IPv4: {primary or '(veja com o comando info)'}")
    print("Pare com Ctrl+C." if not args.seconds else f"Encerra em {args.seconds} s.")
    deadline = time.monotonic() + args.seconds if args.seconds else None
    clients = {}
    try:
        while deadline is None or time.monotonic() < deadline:
            try:
                data, address = sock.recvfrom(2048)
            except socket.timeout:
                continue
            if not data.startswith(MAGIC):
                continue
            if address not in clients:
                print(f"Primeiro pacote de {address[0]}:{address[1]}")
            clients[address] = clients.get(address, 0) + 1
            sock.sendto(data, address)
    except KeyboardInterrupt:
        pass
    finally:
        sock.close()
    for address, total in clients.items():
        print(f"{address[0]}:{address[1]} -> {total} pacotes ecoados")
    if not clients:
        print("Nenhum pacote recebido: confira o IP informado ao cliente, o firewall e o isolamento da rede.")
    return 0


def command_client(args):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(args.timeout)
    try:
        sock.connect((args.host, args.port))
    except OSError as error:
        print(f"ERRO: endereço inválido ou inacessível: {error}")
        return 2
    rtts, refused = [], False
    for sequence in range(args.count):
        payload = MAGIC + sequence.to_bytes(4, "big")
        started = time.monotonic()
        try:
            sock.send(payload)
            while True:
                reply = sock.recv(2048)
                if reply == payload:
                    rtts.append((time.monotonic() - started) * 1000.0)
                    break
        except socket.timeout:
            pass
        except (ConnectionRefusedError, ConnectionResetError):
            refused = True
        remaining = args.interval - (time.monotonic() - started)
        if remaining > 0:
            time.sleep(remaining)
    sock.close()

    received = len(rtts)
    loss = 100.0 * (args.count - received) / args.count
    print(f"Destino {args.host}:{args.port}/UDP  enviados={args.count}  recebidos={received}  perda={loss:.1f}%")
    if received:
        ordered = sorted(rtts)
        p95 = ordered[min(len(ordered) - 1, int(len(ordered) * 0.95))]
        print(f"RTT ms: mín={ordered[0]:.1f}  média={statistics.fmean(rtts):.1f}  p95={p95:.1f}  máx={ordered[-1]:.1f}")
    if received == args.count:
        print("RESULTADO: OK. A rede e o firewall permitem UDP nessa porta.")
        return 0
    if received:
        print("RESULTADO: PARCIAL. Há perda de pacotes (Wi-Fi fraco ou rede congestionada).")
        return 1
    if refused:
        print("RESULTADO: FALHA (conexão recusada). Houve indicação de porta inacessível, possivelmente por resposta ICMP; isso não garante que o host foi alcançado como máquina nem que nada escuta nessa porta.")
    else:
        print("RESULTADO: FALHA (silêncio). Provável firewall, isolamento de dispositivos (rede de convidados) ou IP errado.")
    return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("info", help="mostra os IPv4 deste computador").set_defaults(run=command_info)

    server = commands.add_parser("server", help="eco UDP no computador que será o host")
    server.add_argument("--port", type=int, default=7000)
    server.add_argument("--seconds", type=finite_float, default=0.0, help="encerra após N segundos (0 = até Ctrl+C)")
    server.set_defaults(run=command_server)

    client = commands.add_parser("client", help="envia pacotes ao host e mede perda e RTT")
    client.add_argument("--host", required=True, help="IPv4 do host")
    client.add_argument("--port", type=int, default=7000)
    client.add_argument("--count", type=int, default=50)
    client.add_argument("--interval", type=finite_float, default=0.1)
    client.add_argument("--timeout", type=finite_float, default=1.0)
    client.set_defaults(run=command_client)

    args = parser.parse_args()
    if getattr(args, "port", 1) not in range(1, 65536):
        parser.error("a porta deve estar entre 1 e 65535")
    if getattr(args, "count", 1) < 1:
        parser.error("--count deve ser maior que zero")
    if hasattr(args, "seconds") and args.seconds < 0:
        parser.error("--seconds deve ser maior ou igual a zero")
    if hasattr(args, "timeout") and args.timeout <= 0:
        parser.error("--timeout deve ser maior que zero")
    if hasattr(args, "interval") and args.interval < 0:
        parser.error("--interval deve ser maior ou igual a zero")
    return args.run(args)


if __name__ == "__main__":
    sys.exit(main())
