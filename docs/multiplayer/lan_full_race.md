# Corrida LAN completa — etapa entre #52 e #54

Base: develop, merge #63 (commit `4e08c3b`). A corrida usa os karts e a pista existentes; não altera cenas ou recursos gráficos.

## Como usar

1. Importe o projeto no Godot. Host e clientes devem executar a **mesma build**, com protocolo LAN **9**. A admissão rejeita versões anteriores.
2. No multiplayer, crie uma sala, conecte os clientes, selecione os karts e configure a opção **PREENCHER COM IA** no painel da pista. Só depois marque todos como prontos e inicie a partida.
3. A contagem 3 → 2 → 1 → VAI! é publicada pelo host após as confirmações da cena e da grade. Os clientes não liberam sua própria física.
4. Complete as voltas da pista (o Autódromo tem três). A HUD acompanha o progresso e a posição do kart local. A classificação abre quando o jogador local chega e é atualizada conforme os demais terminam.
5. O botão do host **PREENCHER COM IA: NÃO** é o padrão de uma nova sala. Ao ativá-lo, aparece **SIM (N)**, em que N é o número de vagas humanas livres. Os clientes visualizam a configuração, mas não podem editá-la. As vagas continuam abertas para jogadores até iniciar; a grade é preenchida até seis somente na largada. Alterar a opção invalida a prontidão de todos. Não é mais necessário configurar o Inspector.
6. Esc ou os botões de saída encerram a participação pelo LobbyManager. Se o jogador ainda não terminou, sai da classificação; se terminou, sua chegada permanece. Encerrar a sala como host encerra a sessão de todos. O botão de repetir fica oculto em LAN (o fluxo de repetir single-player permanece).

## Autoridade e sincronização

- O `LobbyManager` mantém as fases e os ACKs de carregamento existentes. O booleano `fill_with_ai` é publicado no snapshot confiável do lobby, é alterável apenas pelo host na fase OPEN e fica congelado durante o início e a corrida. O `LanRace` configura pista, karts humanos, RaceManager e HUD antes do ACK. Na fase RACING, o host monta a grade opcional de IA e envia uma descrição confiável, mesmo que vazia. Aguarda também os ACKs dessa grade antes da contagem; se um participante não confirmar em oito segundos, encerra a sessão. Uma desconexão durante a partida atualiza os ACKs pendentes e a revisão do roster.
- O `RaceManager` em modo autoridade valida a sequência de checkpoints, voltas e ordem de chegada. O primeiro checkpoint é a linha de largada; cada volta conta ao voltar a cruzá-la após todos os demais checkpoints. Checkpoints fora de ordem e passagens de quem terminou não avançam o progresso.
- Humanos usam o peer ID positivo; IA usa IDs negativos definidos somente pelo host. No single-player, a chave de progresso permanece o instance ID **local**. Nenhum instance ID é enviado pela rede.
- A contagem é enviada via RPC confiável, ordenada e restrita à autoridade. As máquinas clientes exibem a contagem e emitem os sinais de HUD ao recebê-la, sem iniciar física. A largura de banda e os buffers de movimento da #52 foram preservados.
- Estado de regras: sala, início, revisão do roster e dicionário de IDs/ordem/progresso/chegadas. Só o host publica, a até 10 Hz quando há mudança. Os clientes validam a revisão e todos os IDs antes de aplicar o snapshot; não recalculam a ordem a partir de posições interpoladas. A HUD usa as mesmas APIs e sinais da corrida local.
- Os `AiController` só existem no host. Os clientes instanciam as mesmas cenas de kart como réplicas sem colisão/física. A IA usa os waypoints da pista existentes.
- Após chegar, um kart deixa de receber comandos e simular movimento LAN, não bloqueia a passagem de outros karts e sua posição final é armazenada. Karts desconectados deixam de existir no conjunto de snapshots; os registros ocultos são liberados na saída da cena. Resultados de finalistas que saíram são preservados.
- Opções e confirmação de saída não pausam a árvore na LAN: neutralizam apenas os controles locais. A pausa e o botão de tentar novamente continuam disponíveis no single-player.

## Caixas e inventário LAN — issue #54, etapa 1

- O `LanRace` cria o `LanItemManager` durante o carregamento, antes do ACK da cena. Cada máquina instancia dez caixas da mesma cena do single-player. O `RaceTrack` usa a ordem dos waypoints para calcular as posições. O índice de cada caixa, de 0 a 9, é seu ID na corrida.
- Na largada, o host liga o monitoramento das áreas. Uma colisão só vale para um participante ativo com slot livre. O host sorteia um item do pool da caixa, equipa o `KartInventory` e marca a caixa indisponível no mesmo callback. Só o host conta o tempo de respawn e reativa a área. As caixas dos clientes exibem os estados recebidos e animam o sprite localmente.
- O RPC confiável `LanItemManager._receive_state` envia sala, início, sequência crescente, disponibilidade de cada caixa por índice, ID do item do destinatário e a revisão da concessão. O primeiro estado sai depois dos ACKs da grade, antes da contagem. O receptor valida o contexto da corrida, a sequência, o vetor de caixas, o ID e a consistência da revisão com o estado do slot. A autoridade do RPC é o host.
- No v8, a concessão e a baixa de uma única caixa saem no mesmo estado confiável. Depois da sincronização inicial, a réplica toca o som quando seu slot estava vazio, a revisão é nova para o piloto e exatamente uma caixa fica indisponível. O host toca somente ao confirmar a coleta do próprio piloto. O player local usa o som, o volume e o bus SFX da caixa. A chegada e a saída cancelam a reprodução pendente.
- O catálogo aceita `nitro`, `oil_slick`, `raccoon_bag` e `shiled` (ID do recurso do escudo). O host mantém os inventários. Cada cliente resolve o ID de seu próprio slot em um `ItemData` para `Hud.set_equipped_item()`.
- A chegada e a desconexão limpam o slot do piloto. As caixas continuam disponíveis para quem ainda está correndo. Quando o último participante ativo termina ou sai, o host cancela os respawns e oculta as caixas. A saída da corrida limpa os estados de itens da cena.

## Solicitação de uso LAN — issue #54, etapa 2

- A ação remapeável `use_item` usa Espaço e o botão A por padrão. A corrida captura uma nova pressão depois de a interface processar o evento. O comando fica bloqueado durante a contagem regressiva, os menus locais e após a chegada.
- O cliente envia `LanItemManager._request_use_item` via RPC confiável com sala, início, sequência do comando e revisão da concessão exibida. O host local chama a mesma validação diretamente. O host identifica o kart pelo remetente real, verifica autoridade, corrida ativa, sala, início, roster, conexão e chegada. Por piloto, aceita sequências crescentes e aplica um limite de seis mensagens por segundo com rajada inicial de quatro. Menus são uma condição local de captura.
- Cada item equipado recebe uma revisão crescente no inventário do kart. O slot vazio usa revisão zero. A sequência impede repetição e a revisão vincula cada comando à coleta que o originou. O host confere o catálogo e a lista local de IDs habilitados antes de chamar `Kart.use_item()`. O inventário consome o item após `ItemData.activate()` confirmar sucesso, emite o sinal de uso e o host publica o slot atualizado. A HUD local muda quando recebe um ID diferente.
- O RPC de uso e a revisão da concessão em `_receive_state` foram introduzidos na versão 6. A suíte de testes usa uma sonda de ativação para verificar as validações de concessão.

## Nitro e escudo LAN — issue #54, etapa 3

- O host autoriza o uso dos itens pelos pilotos humanos e pela IA. A IA usa a rotina de decisão existente e solicita o uso diretamente ao `LanItemManager`. Nitro e escudo usam os IDs `nitro` e `shiled`.
- `KartInventory` consome o slot quando o `ItemData` confirma a ativação. O efeito vive no kart do host. O Nitro usa `KartEffects` para aplicar e renovar o multiplicador e a duração. Renovar durante um Nitro ativo mantém as maiores magnitudes e não repete a apresentação de início. O escudo restaura duração e cargas conforme o recurso da coleta. O host usa `try_absorb_hazard()` para bloquear perigos e determina quebra ou expiração.
- A versão 7 introduziu `_receive_effect`, um RPC confiável da autoridade mantido na versão 8. A grade recebe um estado inicial inativo após os ACKs. Cada transição subsequente inclui sala, início, ID do kart, revisão crescente por kart, estado de Nitro, cargas de escudo, evento e, quando configurado, o recurso de áudio do escudo. O cliente valida contexto, ID no roster atual, revisão e consistência do evento. Mudanças no roster de outros pilotos preservam a sequência do kart ainda ativo.
- O host e as réplicas usam a mesma apresentação de chamas, `TurboAudio` e `ShieldVisual`. A replicação usa transições discretas, inclusive fim, bloqueio e quebra. Os temporizadores ficam no host. O bloqueio de uma carga não reinicia a animação do escudo. Os sons configurados no item são reproduzidos nos eventos correspondentes, com som de bloqueio também na última carga. O recurso padrão do escudo está sem sons atribuídos.
- A chegada limpa o efeito do piloto, e a desconexão limpa a réplica removida. O encerramento da corrida descarta revisões, chamas, proteção e áudio. Os snapshots de movimento mantêm o contrato existente.

## Óleo e Guaxinim LAN — issue #54, etapa 4

- O `LanItemManager` valida a solicitação e dispara o fluxo de ativação de `KartInventory`. O `DeployableItemData` calcula a pose mundial e instancia a cena do catálogo. Na LAN ele delega o ciclo de vida ao `LanHazardManager`, deixando inventário, boxes e transições de Nitro e escudo no gerenciador de itens. O slot só é consumido após a criação bem-sucedida.
- O host é o único a monitorar áreas, aplicar a imunidade do proprietário, validar vítimas, consumir armadilhas e aplicar efeitos. As réplicas usam os mesmos sprites com monitoramento e processamento de colisão desativados. Os IDs positivos são de humanos e os negativos, de IA. O contêiner `TrackEntities` pertence à corrida e contém armadilhas, respingos e áudios temporários, com a pose preservada em coordenadas mundiais.
- O RPC `LanHazardManager._receive_event(sala, início, sequência, evento, dados)` é confiável e restrito à autoridade. `INITIAL []` confirma a pista vazia após os ACKs da grade e antes da contagem. O lobby já fechou a admissão nesse ponto. `SPAWN [item, proprietário, posição, rotação]` usa a sequência da criação como ID. `IMPACT [entidade, vítima, resultado, posição, ângulo]` consome a entidade e apresenta o resultado. `CLOSE []` remove as entidades restantes no fim da participação ativa.
- O receptor valida a sessão, a fase, a sequência seguinte esperada, o catálogo de `oil_slick` e `raccoon_bag`, os IDs da grade confirmada, a existência da entidade, os resultados aplicado/bloqueado e os tipos e limites da pose. A ordenação confiável e a sequência rejeitam repetições e eventos antigos. O payload de armadilhas usa IDs e valores simples, sem caminhos de recursos.
- O óleo usa a derrapagem existente no host e o movimento chega aos clientes pelos snapshots. O impacto publica a origem e o ângulo do respingo, inclusive quando o escudo absorve a poça. A ativação de escudo limpa seletivamente a derrapagem, preservando o Nitro.
- O Guaxinim usa o som posicional configurado na armadilha e exibe o overlay somente na HUD vinculada à vítima humana. Cada impacto autorizado inicia ou renova a apresentação local com os tempos e animações existentes. O evento confiável de ativação do escudo cancela o overlay, incluindo desfoque, tween e áudio. As transições de escudo e os impactos compartilham o mesmo canal confiável, sem depender da comparação de relógios entre máquinas. A IA consome o saco sem acionar HUD humana.
- A chegada ou saída de um piloto bloqueia novos impactos naquele kart e limpa seus efeitos. Armadilhas já lançadas continuam válidas mesmo após a saída ou chegada do proprietário. O encerramento do último participante ativo ou a saída da cena limpa as entidades, efeitos temporários e overlays. Uma nova corrida começa com uma sequência própria e pista vazia.

## Reproduzir testes automatizados

Na raiz do projeto, com Godot e Python 3 instalados, importe os recursos e execute (substitua `godot` pelo caminho do seu executável, se necessário):

```bash
godot --headless --editor --import
python -B tests/multiplayer/run_full_lan_race_tests.py --godot godot
python -B tests/multiplayer/run_lan_items_tests.py --godot godot
python -B tests/multiplayer/run_lan_items_tests.py --godot godot --suite severo
python -B tests/multiplayer/run_lan_menu_tests.py --godot godot
python -B tests/multiplayer/run_lobby_tests.py --godot godot
python -B tests/multiplayer/run_lan_race_tests.py --godot godot --suite headless
python -B tests/multiplayer/run_lan_race_tests.py --godot godot --suite impaired
python -B tests/multiplayer/run_lan_race_tests.py --godot godot --suite graphical
python -B tests/multiplayer/run_lan_menu_tests.py --godot godot --suite menu --captures capturas/menus
python -B tests/multiplayer/run_lan_items_tests.py --godot godot --captures capturas/itens
```

A suíte da corrida completa usa processos reais do jogo em loopback com ENet. Para validar três voltas em tempo curto e reproduzível, o **driver exclusivo de teste** posiciona os karts nas áreas reais dos checkpoints, aguardando os sinais de colisão. Verifica o bloqueio antes da largada, ordem incorreta de checkpoints, autoridade, estado e HUD final iguais, desconexão antes/depois da chegada, opção de IA no lobby e IA apenas no host e três voltas/resultados no single-player.

A suíte de itens posiciona karts nas áreas reais das caixas e armadilhas. Verifica coleta e consumo concorrentes, slot ocupado, respawn, HUD por piloto, imunidade do dono, replicação, colisão, efeitos e limpeza. Usa teclado, controle e RPCs de teste para verificar concessões antigas, excesso de pedidos, mensagens inválidas, menus, chegada e troca de sessão. Exercita os quatro itens em grades com seis karts, em partidas consecutivas e no proxy UDP com 45–75 ms por sentido e 12% de perda desde a admissão. A opção `--suite severo` aplica 80–120 ms por sentido e 20% de perda após a largada. Os testes de áudio contam instâncias de reprodução do motor e verificam o bus. A escuta fica no roteiro manual.

A saída da validação anterior está em [evidências da corrida completa](../evidencias/lan_full_race_tests.txt). A revalidação após adicionar a opção ao lobby está em [evidências da configuração de IA](../evidencias/lan_lobby_ai_tests.txt).

## Resultados da validação manual local

- Duas instâncias no Godot Editor 4.7.2 Stable foram executadas no Linux, no mesmo computador.
- O host criou a sala e o cliente entrou; ambos apareceram no lobby.
- Uma corrida com dois humanos foi concluída normalmente, usando teclado em uma instância e controle físico PS4 na outra. F07 permanece `PARCIALMENTE VALIDADO`, pois não há registro explícito de todas as verificações previstas: três voltas sem IA, largada sincronizada, ultrapassagens observadas, HUD e minimapa corretos e mesma ordem nos dois painéis finais.
- Com dois humanos e quatro IAs, a corrida terminou sem travamentos; a classificação e os resultados foram coerentes. F08 permanece `PARCIALMENTE VALIDADO`, pois não há registro explícito de todas as verificações herdadas de F07: três voltas, largada sincronizada, ultrapassagens observadas, HUD e minimapa corretos e mesma ordem nos dois painéis finais.
- Coleta de itens, óleo, Guaxinim, escudo e efeitos sonoros foram aprovados localmente.
- A saída do cliente pelo Esc, a reconexão e o encerramento da sala pelo host foram aprovados localmente.
- O fechamento abrupto do host fez o cliente retornar quase instantaneamente ao menu, sem tempo exato registrado. F11 permanece `PARCIALMENTE VALIDADO`; as três variantes e suas repetições não foram realizadas.
- F14 permanece `PARCIALMENTE VALIDADO`: teclado, analógico, D-pad, Enter e gamepad na corrida funcionaram, mas X e outros botões de confirmação não confirmam opções no controle PS4.
- F12 permanece `NÃO EXECUTADO`; o teste de limpeza de estado entre partidas não foi realizado. A ausência de revanche é uma limitação separada, fora do MVP.
- F16 permanece `PARCIALMENTE VALIDADO`: seis participantes, 3–4 minutos, sem travamentos ou quedas perceptíveis, mas abaixo dos 10 minutos definidos no roteiro.
- A tela de resultados ofereceu somente `ENCERRAR SALA`; não foi possível iniciar outra corrida na mesma sala e ambos voltaram aos menus ao encerrá-la.
- Este registro não substitui testes em computadores físicos, que permanecem pendentes por não haver um segundo computador disponível.

## Checklist de validação manual (necessário antes do merge)

Os itens abaixo permanecem como roteiro até haver evidência específica para cada cenário. A marcação desta sessão
confirma apenas a abertura de duas instâncias locais com Godot Editor 4.7.2 Stable; não equivale à validação física
nem converte cenários individuais em aprovados.

- [x] Abrir duas instâncias no mesmo computador com Godot Editor 4.7.2 Stable.
- [ ] Sem IA, completar as 3 voltas conduzindo os karts: conferir largada, HUD, ultrapassagens e mesma ordem no painel final.
- [ ] No lobby, alternar PREENCHER COM IA entre SIM/NÃO, conferir o número de vagas e a invalidação de prontidão nos clientes.
- [ ] Com a opção ativa, conferir que as vagas são preenchidas na largada, que a IA se desloca e finaliza a corrida naturalmente.
- [ ] Sair em uma janela durante a corrida; confirmar que a outra prossegue e finaliza. Sair após terminar e confirmar que o resultado fica preservado.
- [ ] Abrir opções no host e conferir que os outros pilotos continuam se movimentando.
- [ ] Coletar e usar os quatro itens com host e cliente. Conferir o slot vazio e a pose das armadilhas nas duas janelas. Cruzar o óleo com Nitro ativo e verificar derrapagem, respingo e retorno à condução.
- [ ] Com host e dois clientes, alternar o coletor, disputar uma caixa e deixar uma IA coletar. Conferir o som exclusivamente na máquina que recebeu o item, ajustar o volume de efeitos e repetir no single-player.
- [ ] Em três janelas, acertar cada piloto com o Guaxinim e conferir a HUD individual, a renovação e a saída. Bloquear as duas armadilhas com o escudo, conferir as cargas e ativar escudo durante óleo e Guaxinim. Verificar os sons dos recursos configurados.
- [ ] Lançar uma armadilha e sair com seu proprietário. Verificar que ela ainda colide com pilotos ativos. Encerrar a corrida com armadilhas e efeitos na pista e confirmar que a próxima sala começa limpa.
- [ ] Continuar pelo botão A com item equipado, testar a tecla remapeada e conferir a limpeza do slot e efeitos na chegada, na desconexão e ao abrir outra corrida.
- [ ] Jogar single-player, inclusive três voltas, resultados, tentar novamente e voltar ao menu.
- [ ] Conferir layout da HUD e sons, capturar imagens/vídeo para anexar à issue.

## Fora do escopo

Internet pública, matchmaking, servidores dedicados, migração de host, revanche automática e alterações na direção da IA. Os resultados continuam parciais enquanto houver pilotos ativos.
