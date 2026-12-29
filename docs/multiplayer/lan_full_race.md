# Corrida LAN completa — etapa entre #52 e #54

Base: develop, merge #63 (commit `4e08c3b`). A corrida usa os karts e a pista existentes; não altera cenas ou recursos gráficos.

## Como usar

1. Importe o projeto no Godot. Host e clientes devem executar a **mesma build**, com protocolo LAN **3** (incompatível com versões antigas).
2. No multiplayer, crie uma sala, conecte os clientes, selecione os karts, marque todos como prontos e inicie a partida.
3. A contagem 3 → 2 → 1 → VAI! é publicada pelo host após as confirmações da cena e da grade. Os clientes não liberam sua própria física.
4. Complete as voltas da pista (o Autódromo tem três). A HUD acompanha o progresso e a posição do kart local. A classificação abre quando o jogador local chega e é atualizada conforme os demais terminam.
5. Para ativar IA, abra `scenes/race/lan_race.tscn` no editor, selecione o nó raiz e ajuste **Corrida completa → Fill To Racers**. O valor 0 (padrão) deixa a corrida só com humanos, 4 preenche a grade até quatro e 6 até seis. A configuração é lida apenas no host; os clientes recebem os modelos, slots e IDs definidos por ele. Não existe seletor desse parâmetro na tela do lobby nesta etapa.
6. Esc ou os botões de saída encerram a participação pelo LobbyManager. Se o jogador ainda não terminou, sai da classificação; se terminou, sua chegada permanece. Encerrar a sala como host encerra a sessão de todos. O botão de repetir fica oculto em LAN (o fluxo de repetir single-player permanece).

## Autoridade e sincronização

- O `LobbyManager` mantém as fases e os ACKs de carregamento existentes. O `LanRace` configura pista, karts humanos, RaceManager e HUD antes do ACK. Na fase RACING, o host monta a grade opcional de IA e envia uma descrição confiável, mesmo que vazia. Aguarda também os ACKs dessa grade antes da contagem; se um participante não confirmar em oito segundos, encerra a sessão. Uma desconexão durante a partida atualiza os ACKs pendentes e a revisão do roster.
- O `RaceManager` em modo autoridade valida a sequência de checkpoints, voltas e ordem de chegada. O primeiro checkpoint é a linha de largada; cada volta conta ao voltar a cruzá-la após todos os demais checkpoints. Checkpoints fora de ordem e passagens de quem terminou não avançam o progresso.
- Humanos usam o peer ID positivo; IA usa IDs negativos definidos somente pelo host. No single-player, a chave de progresso permanece o instance ID **local**. Nenhum instance ID é enviado pela rede.
- A contagem é enviada via RPC confiável, ordenada e restrita à autoridade. As máquinas clientes exibem a contagem e emitem os sinais de HUD ao recebê-la, sem iniciar física. A largura de banda e os buffers de movimento da #52 foram preservados.
- Estado de regras: sala, início, revisão do roster e dicionário de IDs/ordem/progresso/chegadas. Só o host publica, a até 10 Hz quando há mudança. Os clientes validam a revisão e todos os IDs antes de aplicar o snapshot; não recalculam a ordem a partir de posições interpoladas. A HUD usa as mesmas APIs e sinais da corrida local.
- Os `AiController` só existem no host. Os clientes instanciam as mesmas cenas de kart como réplicas sem colisão/física. A IA usa os waypoints da pista existentes.
- Após chegar, um kart deixa de receber comandos e simular movimento LAN, não bloqueia a passagem de outros karts e sua posição final é armazenada. Karts desconectados deixam de existir no conjunto de snapshots; os registros ocultos são liberados na saída da cena. Resultados de finalistas que saíram são preservados.
- Opções e confirmação de saída não pausam a árvore na LAN: neutralizam apenas os controles locais. A pausa e o botão de tentar novamente continuam disponíveis no single-player.

## Reproduzir testes automatizados

Na raiz do projeto, com Godot e Python 3 instalados, importe os recursos e execute (substitua `godot` pelo caminho do seu executável, se necessário):

```bash
godot --headless --editor --import
python -B tests/multiplayer/run_full_lan_race_tests.py --godot godot
python -B tests/multiplayer/run_lobby_tests.py --godot godot
python -B tests/multiplayer/run_lan_race_tests.py --godot godot --suite headless
python -B tests/multiplayer/run_lan_race_tests.py --godot godot --suite impaired
```

A nova suíte usa processos reais do jogo em loopback com ENet. Para validar três voltas em tempo curto e reproduzível, o **driver exclusivo de teste** posiciona os karts nas áreas reais dos checkpoints, aguardando os sinais de colisão; ele não existe no fluxo de jogo nem envia progresso via RPC. Verifica o bloqueio antes da largada, ordem incorreta de checkpoints, autoridade, estado e HUD final iguais, desconexão antes/depois da chegada IA apenas no host e três voltas/resultados no single-player.

A saída das suítes executadas está em [evidências automáticas](../evidencias/lan_full_race_tests.txt).

## Checklist de validação manual (necessário antes do merge)

- [ ] Abrir duas instâncias (idealmente em computadores na mesma rede) com a versão do Godot usada pela equipe.
- [ ] Sem IA, completar as 3 voltas conduzindo os karts: conferir largada, HUD, ultrapassagens e mesma ordem no painel final.
- [ ] Com Fill To Racers = 6, conferir que as vagas são preenchidas, que a IA se desloca e finaliza a corrida naturalmente.
- [ ] Sair em uma janela durante a corrida; confirmar que a outra prossegue e finaliza. Sair após terminar e confirmar que o resultado fica preservado.
- [ ] Abrir opções no host e conferir que os outros pilotos continuam se movimentando.
- [ ] Jogar single-player, inclusive três voltas, resultados, tentar novamente e voltar ao menu.
- [ ] Conferir layout da HUD e sons, capturar imagens/vídeo para anexar à issue.

## Fora do escopo

Internet pública, matchmaking, servidores dedicados, migração de host, revanche automática, sincronização de itens e alterações na direção da IA. A etapa não adiciona um limite de tempo para pilotos que permanecem conectados e não terminam; os resultados continuam parciais enquanto houver pilotos ativos.
