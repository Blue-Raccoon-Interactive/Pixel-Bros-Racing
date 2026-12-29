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

## Etapa 5.1 da issue #64 — Compatibilização com a develop

A integração combina as regras de corrida da develop após as PRs #65 e #66 com a apresentação desacoplada da #64. As duas cenas de corrida conectam os sinais do `RaceManager` aos componentes visuais. O lobby conserva **Preencher com IA** sob controle do host, a replicação da configuração, a invalidação de prontidão, a seleção de pista e kart e o suporte aos controles da #64.

| Arquivo em conflito | Resolução |
| --- | --- |
| `scenes/race/race_test.tscn` | Mantém a HUD, a pausa, as opções e o painel de resultados da #64 e usa a caixa da develop em `res://scenes/itens/item_box.tscn`. A cena de corrida liga a HUD pelo script. |
| `scripts/race/race_manager.gd` | Preserva inicialização manual na LAN, autoridade, modo espelho, checkpoints, voltas, ordem oficial, retiradas, chegadas e transmissão do estado competitivo. A interface pública `get_racers()` consulta `_all_karts()`. `_known_karts()` continua distinguindo os registros necessários à aplicação do estado de rede. |
| `scripts/ui/hud.gd` | Preserva a composição, a tipografia, a paleta, a contagem regressiva e o slot animado da #64. Recebe do fluxo da corrida o traçado, o kart local, os participantes, as voltas e a posição. A espera LAN mostra um traço até a primeira posição oficial. |
| `scripts/ui/track_radar_minimap.gd` | Preserva a escala e o desenho da #64. A grade negociada inclui humanos e IA. O radar ignora referências inválidas e karts ocultos após a desconexão e distingue o kart local. A classificação pode conservar o registro de um piloto que já terminou. |

Na LAN, `LanRaceControls` preserva os botões de opções e a confirmação de saída da #53. O slot mantém a separação visual abaixo dos botões. As opções compartilhadas e a confirmação bloqueiam só os comandos locais, com a árvore de cena e a rede ativas. Ao fechar, as teclas de corrida ainda pressionadas precisam ser soltas. O painel acompanha as chegadas oficiais e o total de competidores após uma retirada, mostra a espera por pilotos e oferece **Encerrar sala** ao host e **Sair da sala** ao cliente. O reinício pertence ao single-player. As etapas de acabamento LAN e a sincronização de itens da #54 permanecem pendentes.

O protocolo LAN v4 mantém a barreira de carregamento, os ACKs, os IDs humanos positivos e os IDs da IA negativos. O perfil A usa comandos a 60 Hz, snapshots a 30 Hz, buffers de 33 ms para o kart local e 100 ms para remotos, limite de 90 comandos por segundo, burst de 12 e expiração de 250 ms. O estado competitivo tem cadência própria de 100 ms quando há alterações. As caixas e o uso de itens continuam desativados na LAN.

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
