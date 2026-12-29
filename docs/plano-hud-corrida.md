# Plano da HUD de corrida

Se o jogo vier a ter turbo por drift, exibir o indicador logo abaixo do painel de posição e volta, no canto superior esquerdo. O indicador deve ser discreto e aparecer somente enquanto houver informação de turbo para o jogador.

## Preferências locais das opções

O `GameState` carrega `user://settings.cfg` no início do jogo. A seção `audio` guarda `music` e `sfx` em escala linear de 0 a 1. A seção `video` guarda `fullscreen` conforme reportado pela janela. A seção `controls` guarda os códigos lógicos das teclas principais que o jogador alterou.

O jogo aplica as alterações imediatamente e espera 600 ms após o último ajuste para gravar. Fechar as opções ou sair normalmente também tenta gravar as mudanças pendentes. No desktop, cada instância usa `settings.cfg.write-lock` para serializar a gravação e relê o arquivo sob o bloqueio. A instância atualiza somente os campos que alterou. Se duas instâncias alterarem o mesmo campo, prevalece a última gravação concluída. Na Web, a gravação usa o sistema de arquivos da página.

A gravação usa um arquivo temporário verificado e mantém uma cópia `.bak` até confirmar a substituição. Se o principal estiver ausente, a leitura usa essa cópia. Quando o arquivo contém erro de sintaxe, são usados os campos que o Godot conseguiu ler e uma cópia `.invalid.*` guarda o original ao reparar. Um valor inválido em um campo usa o padrão daquele campo. Se o armazenamento continuar indisponível ao sair, as alterações pendentes da sessão podem se perder.

O bloqueio é publicado junto com o PID e o instante de início da instância. Após um encerramento abrupto, a próxima gravação recupera o diretório se o processo tiver encerrado ou se o PID pertencer a outro processo. Enquanto o proprietário estiver ativo ou sua identidade não puder ser verificada, a gravação continua pendente e é tentada novamente. A versão anterior usava um `.lock` vazio. Esse diretório é ignorado e deixado no disco porque não identifica seu proprietário. Ao alternar entre essas versões, feche a instância da versão anterior antes de abrir a nova.

Para reproduzir o caso de encerramento abrupto, execute duas instâncias de depuração com o mesmo arquivo de teste. Coloque um breakpoint no início de `_save_pending()` na primeira instância e altere uma opção para pausá-la com o bloqueio adquirido. Altere outra opção na segunda instância e aguarde uma tentativa de salvamento. O arquivo e o bloqueio devem permanecer intactos enquanto a primeira instância estiver ativa. Encerre à força o processo da primeira instância e confira se a segunda grava sem intervenção e preserva os campos anteriores.

Em testes com uma build de depuração, defina `PIXEL_BROS_TEST_SETTINGS` com um caminho de teste. Use o mesmo caminho para testar concorrência e caminhos distintos para isolar cenários. Na Web, o navegador exige interação para entrar em tela cheia. A opção mostra o estado confirmado pelo navegador, inclusive após sair com Esc.

## Remapeamento de teclado

Na aba Controles, selecione a tecla principal da ação e pressione a nova tecla. Esc cancela a captura e devolve o foco ao botão. Ao detectar um conflito, o diálogo mantém a associação atual e permite tentar novamente. As setas alternativas e o gamepad continuam disponíveis. Restaurar padrões pede confirmação, começa com foco em **Não** e restaura W, S, A, D e Espaço.

As preferências válidas entram no `InputMap` antes dos menus e das corridas. Quando o arquivo tem valores inválidos ou repetidos, o carregamento usa as teclas padrão onde necessário e preserva o maior conjunto possível de associações válidas. Gravações concorrentes usam o bloqueio existente e conciliam as cinco ações com os dados em disco. Se houver conflito, as preferências pendentes têm prioridade quando for possível aplicá-las com todas as ações ainda válidas. Cada instância usa o próprio teclado para produzir os valores de controle já transmitidos na corrida LAN.

As opções abertas durante o single-player usam a pausa existente. Ao retomar, teclas de corrida mantidas durante o menu só voltam a atuar depois de soltas e pressionadas novamente.

### Plataformas verificadas

No Windows, a aba Controles foi verificada no jogo com interface gráfica. Os testes abriram as opções pelo menu principal e pela corrida, conferiram as cinco ações, o retorno com teclas ainda pressionadas e a restauração após reinício. A HUD e a classificação foram verificadas com dados fornecidos pelo `RaceManager`. Os testes de gamepad usaram eventos do Godot, sem controle físico.

Os testes de persistência usaram arquivos isolados em instâncias sem interface gráfica. A corrida LAN foi verificada no Windows em loopback, com preferências diferentes no host e no cliente. As suítes de lobby e corrida LAN também exercitaram múltiplas instâncias e, na corrida, atraso e perda de pacotes simulados. Web, Linux, macOS e uma rede entre computadores físicos ficaram fora desta rodada.

A suíte de estabilidade do perfil A registrou uma desconexão na primeira execução. Na segunda, a sessão principal completou 302,9 s e 25 janelas de movimento com seis instâncias, mas o cenário de controle com buffer local de 50 ms expirou antes da largada. O cenário de 50 ms passou em execução isolada, com 24 janelas e retorno ao menu, tanto no commit `07a74f1` quanto com o remapeamento.

## Etapa 6 da issue #64 — Classificação final single-player

A cena de corrida abre o `RaceResultsPanel` quando o `RaceManager` emite `finish_results_opened`. O sinal `finish_results_updated` atualiza a lista conforme os outros pilotos cruzam a linha de chegada. O painel usa a ordem oficial, identifica o jogador pela instância de `Kart` e mostra quantos pilotos finalizaram entre os inscritos. A pista fica visível sob o fundo escurecido e a simulação continua ativa.

O painel reaproveita a fonte pixel art, a `UIPalette` e os sons de navegação dos menus. Os indicadores usam ouro, prata e bronze para o pódio e a linha local traz a marca **VOCÊ**. As linhas usam texto para manter os nomes legíveis no painel compacto. Quando a altura disponível exige rolagem, o cabeçalho e os botões ficam fora da área rolável. O foco inicial é **Jogar de novo** e a confirmação exige um novo acionamento após a abertura.

**Jogar de novo** reinicia a cena com o kart, a pista e as preferências selecionados. **Voltar** retorna ao menu principal. As duas ações usam o mesmo fluxo de troca de cena da pausa e bloqueiam solicitações simultâneas. Se a troca falhar, o painel exibe uma mensagem, reativa os botões e devolve o foco à ação escolhida.

### Validação no Windows

- A suíte gráfica do Godot passou em 207 verificações. Ela exercitou a seleção de kart e pista, a HUD, o minimapa, o uso de item, a contagem regressiva, a pausa, a retomada, o reinício pela pausa, as opções compartilhadas e o remapeamento.
- Eventos de checkpoint controlados testaram os títulos de 1º, 2º, 3º e 5º lugar. Um painel sem instância de kart local testou o título defensivo. As listas parciais e completas foram comparadas com a ordem do `RaceManager`, os nomes reais, a contagem, a identificação do jogador e as cores do pódio.
- Corridas automatizadas com a IA do jogo passaram fisicamente pelos checkpoints e produziram 1º, 2º e 5º lugares nas capturas. A corrida da vitória usou um grid fixo de seis karts, configurado na cena pelo teste. A sequência da vitória foi registrada com 1, 3 e 6 chegadas, com a árvore de cena ativa.
- Eventos Godot de mouse, teclado e gamepad testaram o foco inicial, a navegação, a retenção do foco após novas chegadas, Esc e a proteção contra confirmação mantida. O teste reiniciou após a vitória e fora do pódio, retornou ao menu, iniciou uma nova corrida e induziu uma falha de troca de cena para verificar a recuperação. Uma segunda instância do Godot confirmou a leitura das preferências de áudio, vídeo e controles do arquivo de teste isolado.
- O layout foi verificado a 960 × 540, 1280 × 720, 640 × 360, 1920 × 1080 em tela cheia e em janela 1000 × 750 com a proporção 16:9 do projeto. A janela de 640 × 360 usa a escala padrão e comporta os seis pilotos. A rolagem foi exercitada também em 640 × 360 sem a escala interna, ajustada somente no teste. A lista manteve a posição de rolagem e o rodapé manteve o foco após a atualização.

As capturas vieram da janela real do jogo. Os testes usaram corridas conduzidas pela IA e eventos simulados, incluindo os de gamepad. A rodada de validação foi feita no Windows e na pista Cidade Noturna, a única disponível no seletor. Corridas conduzidas manualmente e controle físico ficaram fora da validação. O Godot registrou um erro de leitura do repositório de certificados do Windows, e as verificações locais concluíram.

### Dependências da etapa multiplayer

A etapa 5 de menu local e minimapa LAN foi temporariamente adiada enquanto as issues #53 e #54 tratam das regras competitivas e dos itens multiplayer. A futura classificação LAN depende da ordem oficial de chegada da sessão, de uma identidade estável para identificar o kart local e de eventos de abertura e atualização compatíveis com as regras e o perfil de corrida acordados nessas issues. A etapa 6 integra o painel exclusivamente à cena single-player.
