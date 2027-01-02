# Integração online com Tube

Issue [#56](https://github.com/Blue-Raccoon-Interactive/Pixel-Bros-Racing/issues/56), etapa 2. Branch `feat/56-online-tube` em cópia separada, baseada na `origin/develop` em `fb9839f7bc7dfaf4c85fecf6e6eb94b453abc866`. A cópia dos PoCs continua em `poc/56-online-multiplayer`. Foram consultados os relatórios `online_poc.md` e `online_poc_windows.md` e o código do PoC Tube.

## Arquitetura e contratos

| Modo | Transporte | Endereço e admissão |
| --- | --- | --- |
| LAN | `ENetMultiplayerPeer` | IPv4 e porta UDP. O protocolo da develop atual é v9, com os mesmos contratos LAN da base. |
| Online | Tube sobre `WebRTCMultiplayerPeer` via WebRTC Native | O host anuncia um código de cinco caracteres no tracker privado. O cliente envia código ao tracker e senha diretamente ao host pelo canal WebRTC. |

O `NetworkManager` usa a mesma `SceneMultiplayer` e o mesmo ciclo de vida para os dois modos. Cancelamento, falhas e encerramento liberam o transporte e restauram `OfflineMultiplayerPeer`. O adaptador carrega os complementos sob demanda. O código aparece após a confirmação do tracker. Se a abertura do WebSocket falhar, o cliente Tube faz até duas novas tentativas dentro do timeout da sessão. O tracker encaminha a sinalização entre host e cliente. O fluxo de dados da corrida passa pelo canal WebRTC.

O host é o peer 1. Os clientes têm IDs únicos estabelecidos pelo transporte e o host usa o remetente fornecido pela API na admissão. O novo RPC de admissão online fica no `NetworkManager`. Os RPCs, caminhos de nós e versão da admissão LAN da base foram preservados. A senha de 1 a 64 caracteres, com pelo menos um caractere diferente de espaço em branco, é conferida pelo host. O host a guarda em memória durante a sessão. O cliente limpa sua cópia após enviar o pedido. Snapshots, tracker e arquivos de configuração ficam sem a senha. A capacidade é seis pilotos humanos contando o host. Um canal de conexão pré-admissão permite devolver o motivo explícito ao excedente. A corrida fecha a admissão e a conexão pré-admissão recebe a rejeição.

A pista, a prontidão, os karts, as vagas de IA, a barreira de largada e o estado da corrida usam os mesmos sistemas para LAN e Online. `LanRace`, `LanRaceInput`, `LanKartReplica`, `RaceManager`, `LanItemManager`, `LanHazardManager`, `KartInventory`, `KartEffects`, HUD e resultados continuam compartilhados. O host simula colisões, física, itens, IA e classificação. O cliente transmite comandos.

Os RPCs existentes ficam no canal padrão 0 com as anotações `authority` e `any_peer` da base. Lobby, itens e eventos continuam com entrega `reliable`. O transporte WebRTC do Godot fornece canais distintos para `reliable`, `unreliable_ordered` e `unreliable` no canal 0. Os comandos e snapshots preservam as anotações de entrega da corrida. O fluxo de aplicação usa números de sequência e identificadores de sessão para descartar dados atrasados ou de outra sala. [Documentação de WebRTCMultiplayerPeer](https://docs.godotengine.org/en/stable/classes/class_webrtcmultiplayerpeer.html).

## Dependências reproduzíveis

Windows testado com Godot `4.7.2.stable.official.ed1daf0bf` e Python 3.13. O projeto declara Godot `4.7` com GL Compatibility. O instalador copia os arquivos da distribuição e suas licenças, incluindo a licença MIT do Tube e as licenças do WebRTC Native e das bibliotecas incluídas. As dependências geradas ficam em `addons/tube` e `addons/webrtc_native`, ignoradas pelo Git. O instalador inclui os binários Windows e Linux do arquivo original. Linux não foi executado nesta validação.

| Pacote | Versão fixada | SHA-256 do ZIP |
| --- | --- | --- |
| Tube 1.1 | [2dfc5c1ef8432af121eee775b5cd4ca2edc93bca](https://github.com/godot-tube/tube/tree/2dfc5c1ef8432af121eee775b5cd4ca2edc93bca) | `85e1cbafda1ea724d4ed3e4792c41c0eb9fe6d2f1c051cf747fd410b59ede535` |
| WebRTC Native | [1.2.2-stable](https://github.com/godotengine/webrtc-native/releases/tag/1.2.2-stable) | `98e9446921740d995bd9ca1be48798dc3c2ceed51e044a25ce18b3cff11f56e5` |

Na raiz do jogo, ajuste o caminho do executável do Godot para a sua instalação. Execute uma das duas formas de instalação e faça a importação.

```powershell
$Godot = 'C:/caminho/Godot_v4.7.2-stable_win64_console.exe'
python tools/install_online_dependencies.py
# Alternativa com os arquivos tube.zip e webrtc.zip do PoC
python tools/install_online_dependencies.py --archive-dir C:/caminho/dos/arquivos
& $Godot --headless --editor --import --path .
& $Godot --headless --path . --quit-after 30
```

## Execução em dois computadores

1. Prepare a mesma versão do jogo e dos addons nos dois computadores. Na máquina do tracker, use o IPv4 privado da interface LAN ou VPN. O exemplo usa `192.168.1.10`. O firewall dessa máquina deve aceitar TCP 17702 somente na rede de teste.
2. Abra um PowerShell para o tracker. A execução é independente do projeto principal e confirma a escuta com `SIGNAL_READY`.

   ```powershell
   & $Godot --headless --path tools/online_tube/tracker --script res://tube_tracker.gd -- --bind=192.168.1.10 --port=17702
   ```

3. Em cada computador, configure o mesmo endpoint no shell que vai iniciar o jogo. Para repetir em loopback com duas instâncias, use `127.0.0.1` no tracker e na variável.

   ```powershell
   $env:PBR_TUBE_TRACKER = 'ws://192.168.1.10:17702'
   & $Godot --path .
   ```

4. No host, abra Multiplayer, selecione Online, crie uma sala com senha e copie o código no lobby. Em um canal privado, compartilhe o código e a senha com o segundo piloto. No cliente, selecione Online e informe os dois campos. Verifique nomes, karts, pista, prontidão, largada, três voltas e classificação em ambas as instâncias.
5. Para validar via VPN, repita com o IPv4 privado da interface VPN e permita o acesso ao tracker somente aos participantes. O tracker aceita loopback, RFC 1918 ou a faixa `100.64.0.0/10` usada por algumas VPNs.

### Sinalização, ICE e futura validação pública

- O tracker exige uma interface privada explícita ou usa loopback por padrão. Ele valida o namespace do aplicativo, associa sala e peer ao socket e limita conexões e mensagens. Em `ws://`, use uma rede privada confiável. O código é um identificador de sala e a senha é exigida na admissão. Sala e credenciais temporárias devem circular somente entre os participantes.
- `PBR_TUBE_TRACKER` aceita `ws://` e `wss://`. Uma futura integração autorizada com WSS precisará de terminação TLS com certificado confiável e encaminhamento WebSocket para o tracker privado. O cliente usa a validação de certificados do Godot.
- `PBR_STUN_URLS` aceita URLs STUN separadas por vírgulas. Para habilitar TURN, forneça `PBR_TURN_URL`, `PBR_TURN_USER` e `PBR_TURN_CREDENTIAL` temporários no ambiente de cada processo. O jogo envia essas configurações ao cliente ICE. O tracker encaminha SDP e candidatos entre host e cliente. A validação local deixou STUN e TURN sem configuração.
- A queda do tracker após a abertura da sala impede novas admissões. Os canais WebRTC estabelecidos têm ciclo de vida próprio. Para reabrir a entrada, crie outra sala com o tracker disponível.
- Uma validação externa autorizada deve usar dois acessos independentes e confirmar o tipo do par ICE selecionado. Teste a comunicação direta e, separadamente, um ambiente que exija candidato `relay` e gere tráfego verificável no servidor TURN. O teste de CGNAT exige uma conexão que de fato passe por CGNAT.

## Execução das suítes

Cada executor inicia processos reais do jogo. Os cenários Online iniciam também um tracker Godot privado em loopback. Os cenários com proxy de datagramas da suíte ENet seguem disponíveis em LAN. A rodada de referência de itens foi feita na develop limpa antes das mudanças.

```powershell
$env:PYTHONUTF8 = '1'
$env:PYTHONDONTWRITEBYTECODE = '1'
python tests/multiplayer/run_lobby_tests.py --godot $Godot --transport online
python tests/multiplayer/run_lan_race_tests.py --godot $Godot --transport online --suite headless
python tests/multiplayer/run_full_lan_race_tests.py --godot $Godot --transport online
python tests/multiplayer/run_lan_menu_tests.py --godot $Godot --transport online --suite all
python tests/multiplayer/run_lan_items_tests.py --godot $Godot --transport online --suite integracao
python tests/multiplayer/run_lobby_tests.py --godot $Godot --transport lan
python tests/multiplayer/run_lan_race_tests.py --godot $Godot --transport lan --suite headless
python tests/multiplayer/run_full_lan_race_tests.py --godot $Godot --transport lan
python tests/multiplayer/run_lan_items_tests.py --godot $Godot --transport lan --suite integracao
python tests/multiplayer/run_lan_race_tests.py --godot $Godot --transport lan --suite impaired
```

Na develop limpa, execute `python tests/multiplayer/run_lan_items_tests.py --godot $Godot --suite audio` para reproduzir a referência de volume. Para conferir o comportamento sem dependências, use outra cópia da branch sem `addons/tube` nem `addons/webrtc_native`. Importe e execute essa cópia com os mesmos caminhos relativos.

```powershell
& $Godot --headless --editor --import --path .
python tests/multiplayer/run_lobby_tests.py --godot $Godot --without-online-addons
python tests/multiplayer/run_full_lan_race_tests.py --godot $Godot --transport lan
```

## Resultados

| Requisitos | Evidência local |
| --- | --- |
| 1–2. Importação e inicialização | Instalação verificada com 76 arquivos do Tube e 22 do WebRTC Native. Importação e inicialização com código de saída 0. Logs `final-install.log`, `final-import.log` e `final-boot.log`. |
| 3–9. Criação, convite, senha incorreta, dois e seis pilotos, seleção, prontidão e largada | A suíte de lobby Online completou sete cenários, incluindo os fluxos da interface de teste. Confirmou host com ID 1, IDs distintos, timeout, cancelamento e retomada. Log `online-lobby-retry.log`. |
| 10–12. Três voltas, movimento, colisões e preenchimento por IA | Chegada ao fim da terceira volta, colisões e controles simultâneos em grades de dois a seis, e física/IA processadas pelo host. Logs `online-full.log` e `online-race-retry.log`. |
| 13–17. Nitro, Escudo, Óleo, Guaxinim e coleta concorrente | As verificações funcionais passaram nos dois transportes. A suíte incluiu IA usando os quatro itens, disputa pela mesma caixa no mesmo tick e uso simultâneo dos quatro itens com seis humanos. Asserções de volume detalhadas abaixo. Logs `online-items-final.log` e `lan-items-final.log`. |
| 18–19. Classificação e HUD | Três voltas com classificação e resultados iguais entre as instâncias, HUD de corrida por piloto e inventários individuais na disputa de itens. Os menus em corrida e resultados também passaram. Logs `online-full.log`, `online-items-final.log` e `online-menu-final.log`. |
| 20–25. Quedas, reuso, RPCs, entrada tardia e lotação | Queda do cliente e do host, retorno ao menu, abertura de outra sala, RPCs inválidos rejeitados, entrada após início recusada e sétimo participante recusado. A queda abrupta do host foi detectada após cerca de 14,1 s no teste Online. Logs `online-lobby-retry.log`, `online-race-retry.log` e `online-menu-final.log`. |
| 26–27. Regressões LAN e single-player | ENet completou lobby, corrida, classificação, movimento, colisões e o cenário com proxy UDP (45–75 ms de atraso por sentido e 12% de perda configurada). Single-player completou três voltas e repetição. A cópia sem addons importou e repetiu LAN e single-player e exibiu aviso ao criar ou entrar em Online antes de reabrir uma sala LAN. Logs `lan-lobby.log`, `lan-race.log`, `lan-full.log`, `lan-impaired.log`, `no-addons-import.log`, `no-addons-lan-full.log` e `no-addons-online-ui.log`. |

**Volume de coleta.** A suíte integrada registrou quatro testes aprovados e três falhas por transporte. As três falhas aplicam a mesma asserção de volume, com expectativa de 6,976 dB e leitura de 6,857 dB. O teste dedicado reproduziu a leitura na develop limpa (`baseline-develop-audio.log`). Nas duas verificações integradas, a asserção de volume é reportada após as verificações funcionais, preservando a expectativa e a tolerância originais. Os parâmetros de áudio foram mantidos.

**Apresentação do Guaxinim.** A develop limpa também reproduziu a chamada inválida a `play_trigger_audio` nas verificações de IA e armadilhas (`clean-develop-hazards.log`). A chamada foi alinhada à assinatura atual. Os dois cenários passaram em LAN e Online.

**Sinalização.** As primeiras rodadas tiveram falhas intermitentes durante o handshake WebSocket. A sondagem isolada abriu 16 salas consecutivas (`tracker-stress-diagnostic.log`), mas uma nova rodada completa reproduziu a falha. O tracker aceitou o TCP e o socket fechou antes do anúncio (`online-lobby-trace1.log`). A integração passou a refazer conexões interrompidas nessa fase, no máximo duas vezes e sob o timeout existente. Um tracker de teste encerrou a primeira conexão TCP do host e a primeira do cliente. Ambos se recuperaram e sincronizaram o lobby (`tracker-handshake-fault.log`). O Godot também registrou aviso de leitura do repositório de certificados do Windows nesta máquina, inclusive na base. A validação de certificados WSS permanece pendente. Os arquivos citados foram salvos em `.godot/` na cópia de implementação.

| Topologia | Cobertura |
| --- | --- |
| Loopback | Godot real no Windows, WebRTC direto com tracker WS local e ENet em execuções separadas. |
| LAN entre computadores | Pendente. O procedimento acima usa tracker privado e IPs do segmento LAN. |
| VPN privada | Pendente. O endereço de escuta deve ser o IPv4 da interface VPN. |
| Internet pública e CGNAT real | Pendente. Esta etapa teve acesso somente à infraestrutura de teste local. |
| TURN e WSS | Pendente. A configuração está integrada. A validação exige credenciais temporárias, infraestrutura privada autorizada, certificado confiável e confirmação do caminho ICE. |

A interface da etapa 2 usa os controles e cenas já existentes. A revisão visual e o acabamento ficam para a etapa 3, após autorização. A revisão final desta etapa cabe ao responsável pelo projeto.

## Arquivos

- `.gitignore` e `tools/install_online_dependencies.py` registram a instalação local opcional e a verificação dos arquivos.
- `tools/online_tube/` inclui a extensão curta do cliente Tube e o projeto do tracker privado.
- `scripts/network/network_manager.gd`, `online_tube_transport.gd` e `lobby_manager.gd` integram transporte, admissão e ciclo de vida.
- `scripts/ui/multiplayer_menu.gd` e `lobby.gd` acrescentam o seletor, formulários e convite.
- `scripts/network/lan_hazard_manager.gd` e `scripts/items/raccoon_bag.gd` ajustam a chamada de apresentação do Guaxinim à assinatura da develop. A vítima local usa o áudio que a develop já configura, com os mesmos parâmetros e sem mudanças na simulação ou nos efeitos. O RPC de impacto permanece igual.
- `tests/multiplayer/lobby_peer.gd` e os cinco executores acima reutilizam as suítes nos dois transportes.
- `docs/multiplayer/online_tube_integration.md` registra a entrega e seus limites.

## Git

A árvore de implementação está na branch `feat/56-online-tube`. As alterações estão disponíveis localmente para revisão. O `git status --short --branch` da cópia original confirmou a branch `poc/56-online-multiplayer` e os três caminhos locais preservados, incluindo `experiments/` e os dois relatórios da etapa 1.

```text
## feat/56-online-tube
 M .gitignore
 A docs/multiplayer/online_tube_integration.md
 M scripts/items/raccoon_bag.gd
 M scripts/network/lan_hazard_manager.gd
 M scripts/network/lobby_manager.gd
 M scripts/network/network_manager.gd
 A scripts/network/online_tube_transport.gd
 A scripts/network/online_tube_transport.gd.uid
 M scripts/ui/lobby.gd
 M scripts/ui/multiplayer_menu.gd
 M tests/multiplayer/lobby_peer.gd
 M tests/multiplayer/run_full_lan_race_tests.py
 M tests/multiplayer/run_lan_items_tests.py
 M tests/multiplayer/run_lan_menu_tests.py
 M tests/multiplayer/run_lan_race_tests.py
 M tests/multiplayer/run_lobby_tests.py
 A tools/install_online_dependencies.py
 A tools/online_tube/.gdignore
 A tools/online_tube/tracker/project.godot
 A tools/online_tube/tracker/tube_tracker.gd
 A tools/online_tube/tracker_client.gd.in
```

`git diff --stat` totalizou 21 arquivos, 1.070 inserções e 80 remoções. `git diff --check` terminou com código 0 e saída vazia.
