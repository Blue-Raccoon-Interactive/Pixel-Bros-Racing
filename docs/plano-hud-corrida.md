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

Na etapa 6, a integração do painel ocorreu na cena single-player. A classificação LAN dependia da ordem oficial de chegada da sessão, de uma identidade estável para o kart local e de eventos de abertura e atualização compatíveis com as regras da corrida multiplayer.

## Etapa 5.1 da issue #64 — Compatibilização com a develop

A integração combina as regras de corrida da develop após as PRs #65 e #66 com a apresentação desacoplada da #64. As duas cenas de corrida conectam os sinais do `RaceManager` aos componentes visuais. O lobby conserva **Preencher com IA** sob controle do host, a replicação da configuração, a invalidação de prontidão, a seleção de pista e kart e o suporte aos controles da #64.

| Arquivo em conflito | Resolução |
| --- | --- |
| `scenes/race/race_test.tscn` | Mantém a HUD, a pausa, as opções e o painel de resultados da #64 e usa a caixa da develop em `res://scenes/itens/item_box.tscn`. A cena de corrida liga a HUD pelo script. |
| `scripts/race/race_manager.gd` | Preserva inicialização manual na LAN, autoridade, modo espelho, checkpoints, voltas, ordem oficial, retiradas, chegadas e transmissão do estado competitivo. A interface pública `get_racers()` consulta `_all_karts()`. `_known_karts()` continua distinguindo os registros necessários à aplicação do estado de rede. |
| `scripts/ui/hud.gd` | Preserva a composição, a tipografia, a paleta, a contagem regressiva e o slot animado da #64. Recebe do fluxo da corrida o traçado, o kart local, os participantes, as voltas e a posição. A espera LAN mostra um traço até a primeira posição oficial. |
| `scripts/ui/track_radar_minimap.gd` | Preserva a escala e o desenho da #64. A grade negociada inclui humanos e IA. O radar ignora referências inválidas e karts ocultos após a desconexão e distingue o kart local. A classificação pode conservar o registro de um piloto que já terminou. |

Na etapa 5.1, `LanRaceControls` preservou temporariamente os botões de opções e a confirmação de saída da #53. A integração antecipou a HUD e o minimapa da etapa 5.2 e o painel de resultados da etapa 5.4. O painel acompanha as chegadas oficiais e o total de competidores após uma retirada, mostra a espera por pilotos e oferece **Encerrar sala** ao host e **Sair da sala** ao cliente. O reinício pertence ao single-player.

A integração da issue #64 usou o protocolo LAN v4 com a barreira de carregamento, os ACKs, os IDs humanos positivos e os IDs da IA negativos. O perfil A usa comandos a 60 Hz, snapshots a 30 Hz, buffers de 33 ms para o kart local e 100 ms para remotos, limite de 90 comandos por segundo, burst de 12 e expiração de 250 ms. O estado competitivo tem cadência própria de 100 ms quando há alterações. A coleta de caixas foi acrescentada no [protocolo v5 da issue #54](multiplayer/lan_full_race.md#caixas-e-inventário-lan--issue-54-etapa-1).

### Recursos e áudio

O jogo integrado carrega os recursos de itens de `res://scenes/itens/`, incluindo o overlay do guaxinim em `hud.tscn`. A busca por referências estáticas em `preload`, `load` e `ext_resource` encontrou três caminhos legados do utilitário `tools/apply_drift_setup.gd`, já ausentes em develop e fora dos fluxos de corrida. Os demais achados foram dois exemplos em comentários do addon Godot AI. A importação e a inicialização do menu e das corridas confirmaram o carregamento das cenas da integração.

A caixa de item usa `item_caixa_coletada_01.wav` no bus `SFX`, controlado pelo OptionsMenu. Os arquivos importados `guaxinim_aparece_01.wav`, `guaxinim_saco_soltar_01.wav`, `oleo_derrapar_01.wav`, `oleo_soltar_01.wav` e `turbo_ativar_01.wav` ainda aguardam associação a cenas ou scripts. Os campos de áudio do escudo também permanecem sem preenchimento. O teste exercitou a reprodução da coleta e o volume do bus pelo Godot.

### Validação da integração

Os testes executaram Godot `4.7.2.stable.official.ed1daf0bf` no Windows 10 x64, em modo headless e com renderização gráfica OpenGL Compatibility. Os testes de interface usaram eventos simulados e capturas da janela do jogo. As sessões ENet usaram processos na mesma máquina em loopback. Pilotagem manual, controle físico e rede entre computadores físicos ficaram fora desta rodada.

- O single-player passou em 207 verificações gráficas, incluindo seleção, posição, minimapa, pausa, opções, remapeamento, classificação dinâmica, reinício e retorno ao menu. Uma corrida adicional percorreu fisicamente os checkpoints com seis karts conduzidos pela IA, completou três voltas por kart e manteve a corrida ativa enquanto a lista foi atualizada até a sexta chegada. Outra instância releu áudio, vídeo e teclado do arquivo de preferências isolado. Um teste isolado confirmou que a gravação espera por um proprietário ativo e recupera o bloqueio após o encerramento do processo, preservando os outros campos.
- As 36 verificações de itens passaram e exercitaram coletas por colisão, uso pela tecla de item, animação do slot, duas cargas do escudo contra óleo e guaxinim, remoção do overlay, expiração do escudo e do nitro e a suspensão do efeito e do temporizador de limpeza do óleo durante a pausa.
- `run_full_lan_race_tests.py` passou nos quatro cenários. Host e cliente concordaram após três voltas, com 19 passagens por checkpoints validadas por piloto. A suíte também verificou desconexões antes e depois da chegada, preservação de resultados, grade com seis e IA exclusivamente no host. `run_lobby_tests.py` passou nos sete cenários.
- `run_lan_race_tests.py` passou nas suítes headless, impaired e gráfica. O proxy da suíte impaired aplicou 45–75 ms de atraso por sentido e 12% de perda configurada. Duas janelas gráficas adicionais confirmaram o minimapa com seis karts, a retirada do marcador após saída, as opções locais com rede ativa, a saída pela confirmação e o encerramento pelo painel de resultados.
- A primeira importação apontou três dependências ausentes na cena dos controles LAN. A primeira execução das suítes de lobby e de corrida completa revelou acesso precoce ao autoload ao usar `--script`. Após os ajustes, a importação e as duas suítes passaram. A primeira captura da pausa apontou o rodapé redundante e o tamanho correspondente. A repetição confirmou a remoção do rodapé e preservou Esc para retomar.
- O teste avulso de itens exigiu carregar a cena depois do autoload e separar os eventos simulados de tecla por quadros. O teste isolado de bloqueio passou após explicitar o tipo de uma variável do executor. A falha de troca de cena provocada no teste de navegação foi recuperada conforme esperado. O aviso do repositório de certificados do Windows permaneceu nos registros, com os cenários locais concluídos.

## Etapa 5.3 da issue #64 — Menu local durante a corrida LAN

Esc abre **Menu da corrida** na instância local, com foco em **Continuar**. O menu reaproveita a cena, a tipografia, a paleta, os estilos de foco e os sons da pausa single-player. O adaptador `LanRaceControls` seleciona **Encerrar sala** ou **Sair da partida** pela identidade de rede do jogador e oferece as opções compartilhadas. A HUD conserva posição, voltas, contagem e minimapa. Os botões permanentes e o slot de item ficam fora da apresentação LAN.

Esc volta um nível por vez. Cancela a captura de tecla ou a confirmação ativa, retorna das opções ao menu e, no nível principal, retoma a direção e restaura o cursor. A confirmação de saída começa em **Cancelar**. Se o host confirmar, o fluxo do `LobbyManager` encerra a sala e devolve todos ao menu multiplayer. A confirmação de um cliente retira somente aquele piloto e preserva o tratamento de classificação da #53.

O menu bloqueia os comandos do kart local em todos os painéis. O host continua processando os controles dos clientes e o cliente continua enviando aceleração, freio e direção neutros na cadência normal. Ao retomar, ações ainda pressionadas exigem liberação e novo acionamento, incluindo teclas remapeadas, setas e eixos de gamepad. A simulação continua processando inércia, colisões, IA, regras de corrida e snapshots com os parâmetros do perfil A descritos na etapa 5.1.

Uma chegada local dá prioridade ao painel oficial de resultados. A corrida interrompe a captura ou confirmação pendente, grava preferências já aplicadas, transfere o foco e exige um novo acionamento para confirmar uma ação no painel. As próximas chegadas continuam atualizando a classificação. A interrupção da sessão local fecha os modais e segue o fluxo de desconexão da #53.

### Validação da etapa 5.3

Os testes usaram Godot `4.7.2.stable.official.ed1daf0bf` no Windows 10 x64, em modo headless e com OpenGL Compatibility. As capturas vieram de janelas reais da corrida em 1920 × 1080. A automação usou teclado, mouse e gamepad simulados e sessões ENet em loopback. Nos testes dirigidos de chegada, os karts foram posicionados nas áreas de checkpoint da pista. Pilotagem manual, gamepad físico, rede entre computadores e outras plataformas ficaram fora da validação.

- `run_lan_menu_tests.py` abre o menu no host e no cliente, confere foco, cursor, textos, ausência de reinício, navegação por mouse, teclado e gamepad, repetição de Esc e a hierarquia das opções. Exercita as três abas, áudio, o interruptor de tela cheia, remapeamento, conflitos, restauração e persistência local. Confere aceleração e freio neutros, retomada com seta, tecla remapeada e gatilhos mantidos e retomada da direção pelo analógico.
- Com os dois menus abertos por 456 ms, o host recebeu 22 novos comandos neutros e o relógio de snapshots avançou 466 ms. O teste também verificou movimento da IA e dos marcadores, inércia, contagem regressiva, mudança de volta e posição, árvore de cena ativa e direção remota com apenas um menu aberto.
- A suíte confirma e cancela as duas saídas. Exercita desconexão no menu, nas opções, durante captura, na confirmação de restauração e na confirmação de saída. O caso de captura inclui queda abrupta do host. O painel de resultados assume com o menu, uma captura ou uma confirmação aberta, recebe chegadas posteriores e exige novo acionamento. O resultado preservou uma mudança de áudio aplicada antes da chegada.
- A corrida completa da #53 passou nos quatro cenários, com três voltas e 19 passagens por checkpoints por piloto no cenário de chegada. O lobby passou nos sete cenários. A #52 passou em headless, rede simulada e gráfico, com atraso de 45–75 ms por sentido e 12% de perda no proxy. A recuperação após a queda abrupta do host no cenário headless levou 6,9 s.
- A regressão gráfica de single-player passou em 207 verificações, incluindo pausa, opções, remapeamento, HUD e resultados. Outra instância confirmou a leitura das preferências e um teste isolado confirmou a recuperação de um bloqueio abandonado. As 36 verificações gráficas de itens passaram, incluindo coleta, duas cargas e expiração do escudo, nitro e pausa do óleo.
- A importação headless concluiu. O Godot registrou falhas na leitura de certificados do Windows e na gravação dos logs da aplicação e das preferências do editor no ambiente. O teste avulso dos resultados single-player encerrou com zero falhas nas verificações e registrou quatro instâncias de objetos e dois recursos ainda retidos na saída.

### Perfil A

- Na primeira execução, o benchmark expirou ao aguardar a liberação da grade nos cinco cenários. As duas primeiras execuções da estabilidade expiraram no mesmo ponto. O executor passou a ativar os relatórios periódicos até a largada e a desativá-los antes de medir. Uma chamada intermediária do benchmark com `--profile a` foi rejeitada pela linha de comando.
- O benchmark com `--profile A` passou nos cinco cenários com as configurações originais. Foram cinco janelas por cenário, com 36 amostras de latência nos cenários com dois karts. Passaram as verificações de limites e expiração dos comandos, de retomada após perda simulada e de saída. Os valores de CPU dessa rodada correspondem ao lançador console do Godot no Windows.
- A primeira estabilidade após o ajuste de relatórios completou seis janelas, chegando a 65,3 s com seis instâncias conectadas. A execução falhou quando um cliente desconectou numa janela posterior, com atraso e perda simulados.
- A repetição com o executável nativo do Godot passou com a mesma semente (`5241`) e os mesmos critérios. As seis instâncias permaneceram na mesma corrida por 302,8 s e 25 janelas. Todos retornaram ao menu após a confirmação do host, com dois datagramas de encerramento descartados no enlace selecionado pelo teste. O último retorno foi observado após 13,6 s.
- O controle com buffer local de 50 ms passou em 24 janelas e todos voltaram ao menu. Nas 24 janelas comparadas, o percentil 95 da duração dos episódios em que o kart local permaneceu parado foi de 50,0 ms com o buffer de 33 ms e de 33,4 ms com o de 50 ms. O controle de 50 ms foi aplicado somente pelo executor.

### Refinamentos finais da etapa 5.3

O aviso **A corrida continua** e seu espaço no rodapé foram removidos. A caixa do host e a do cliente passaram de 310 × 264 para 310 × 239 unidades lógicas em 960 × 540 e 1280 × 720. O último botão termina a 16 unidades da borda inferior, conforme as margens do painel, e o centro fica a meia unidade lógica do centro da tela no eixo vertical devido ao arredondamento. Os botões medem 270 × 42, com intervalo de 8 unidades. Os quatro PNGs de corrida foram capturados em janelas reais. Na pausa single-player, o painel manteve 310 × 289 e a comparação antes e depois com fundo idêntico produziu os mesmos pixels nas duas resoluções.

O menu principal iniciava `Menu-music.ogg` por dois caminhos no mesmo processo. A cena tinha um `AudioStreamPlayer2D` com `autoplay` no bus `Music`, e o script também solicitava a faixa ao autoload `MenuMusic` em `_ready()`. A correção removeu o player automático e a referência da cena à faixa. `MenuMusic` continua responsável pela música e reaproveita a reprodução quando já está em andamento. O player de efeitos da interface continua no bus `SFX`.

| Estado medido | Antes | Depois |
| --- | --- | --- |
| Menu principal na inicialização e após retornar | 2 players ativos no mesmo processo | 1 player ativo |
| Seleção de kart e pista, corrida e resultados single-player | 1 player ativo | 1 player ativo |
| Pausa single-player e opções abertas pela pausa | 0 ativos, com o player global pausado | 0 ativos, com retomada do mesmo player |
| Lobby, corrida LAN, menus locais, resultados e retornos | — | 1 no host e 1 no cliente, em processos distintos |

A medição acompanhou a identidade e a posição de reprodução do player global em entradas e saídas, duas aberturas de opções em cada fluxo, dois reinícios single-player e três corridas LAN. Incluiu saída pelos resultados, saída do cliente com o host ainda em corrida e encerramento pelo host com o cliente conectado. Uma faixa por processo pode ser ouvida em conjunto quando host e cliente rodam no mesmo computador. As mudanças de volume no cliente foram verificadas separadamente nos buses `Music` e `SFX`, com níveis próprios no host e arquivos de configuração isolados no teste. Novos processos confirmaram a leitura dos volumes ajustados em single-player (0,42 e 0,66) e no cliente LAN (0,39 e 0,58).

- Passaram a suíte gráfica do menu local LAN, incluindo opções, remapeamento, neutralização de comandos, desconexões, resultados e confirmações, os quatro cenários da corrida completa e os sete cenários do lobby. A sincronização LAN passou em headless, com janelas reais e com atraso de 45–75 ms por sentido e 12% de perda configurada no proxy UDP.
- A regressão gráfica single-player passou em 207 verificações de pausa, opções, transições, resultados e persistência. Uma segunda instância confirmou a leitura das preferências de áudio, vídeo e remapeamento. O teste também verificou a recuperação após uma falha provocada de troca de cena.
- A validação usou Godot `4.7.2.stable.official.ed1daf0bf` no Windows, OpenGL Compatibility, ENet em loopback, entradas simuladas e um catálogo com uma pista configurada. A instrumentação temporária contou players e mediu a posição da faixa por processo. A validação não cobriu outras plataformas, rede entre máquinas ou controles físicos.
- O primeiro teste avulso de captura LAN tentou ler o resultado antes do fim da renderização. A tentativa seguinte presumiu retorno direto ao menu principal. O executor foi corrigido para aguardar o relatório da captura e passar pelo menu multiplayer antes de voltar. O Godot registrou erros de leitura de certificados do Windows. A regressão avulsa single-player passou nas verificações e registrou quatro instâncias de objetos e dois recursos ainda retidos na saída.
