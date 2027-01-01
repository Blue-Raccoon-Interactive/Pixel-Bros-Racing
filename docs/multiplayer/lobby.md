# Lobby multiplayer LAN

No menu principal, abra **Multiplayer → Criar sala** ou **Multiplayer → Entrar na sala**. Uma sala aceita de dois a seis participantes para iniciar, incluindo o host. A porta UDP padrão é `7000`. Os nomes aceitam de 1 a 16 caracteres, com letras, números, espaços internos, ponto, hífen ou sublinhado.

O host e os clientes precisam usar a versão 9 do protocolo LAN. Cada amostra de movimento passa de sete para dez valores por kart. Os três novos valores indicam se o kart está na grama, o número do impacto e o ângulo da normal da colisão. A réplica apresenta cada impacto uma vez. Só a câmera do piloto atingido pode tremer, conforme a preferência local em **Opções → Vídeo**.

O botão **Copiar** do host inclui o endereço e a porta. Ao colar `IPv4:porta` em **IP do host**, o formulário preenche os dois campos. Um endereço inserido sem porta mantém o valor atual de **Porta UDP**.

## Arquitetura

- `LobbyManager` é um Autoload que usa o `NetworkManager` da issue #50 para abrir e fechar conexões ENet. O host mantém o estado da sala e publica snapshots completos com IDs de sala e de início, revisões, jogadores, slots, karts, pista, preenchimento com IA, prontidão e fase.
- A admissão, o início e a lista de participantes usam RPCs confiáveis. A admissão valida a versão do protocolo (`9`), o identificador do pedido e o nome de um peer conectado que aguarda entrada. Kart e prontidão usam o remetente informado pelo Godot e exigem uma sala aberta e um participante admitido. A confirmação de prontidão também exige a revisão da configuração e o kart atuais. Só o host publica o estado da sala ou autoriza o início.
- `LobbyCatalog` usa os karts e atributos existentes e cruza o catálogo de pistas com as cenas disponíveis e suas miniaturas. O Autódromo é a pista disponível. Karts podem ser escolhidos por mais de um jogador.
- `multiplayer_menu.tscn` contém os painéis de criação e entrada. `lobby.tscn` contém seis slots, seleção pessoal de kart e o painel da pista. As telas usam `UIPalette`, fonte, sprites e áudio do jogo, com escala proporcional a partir de 1280×720. A seleção single-player continua em `selection.tscn`.
- No menu principal, **Iniciar jogo**, **Multiplayer**, **Opções** e **Sair** compartilham o controle de navegação. A primeira ação válida bloqueia as demais até concluir a transição. Se o carregamento falhar, o menu reativa os botões e restaura o foco anterior.
- Entradas, saídas, mudanças de pista e alterações no preenchimento com IA invalidam a prontidão de todos. A troca de kart invalida a prontidão do jogador que a fez. O host pode iniciar quando há pelo menos dois participantes e todos estão prontos. Ao sair ou perder a sessão, o lobby descarta jogadores, revisões, fase e dados da tentativa anterior.

## Preenchimento de vagas com IA

No painel da pista, o host pode alternar **PREENCHER COM IA: SIM/NÃO**. Por padrão, a opção está desativada em toda nova sala. Quando ativada, a interface mostra a quantidade de IAs previstas nas vagas livres; elas ainda podem ser ocupadas por jogadores reais. Os clientes veem a opção em modo somente leitura.

Ao iniciar, o host instancia IA para completar a grade até seis. A quantidade depende das vagas efetivamente livres naquele momento. A opção fica bloqueada durante o início e a corrida; o host continua sendo o único a simular a IA.

## Início sincronizado

| Etapa | Confirmação | Prazo padrão no host |
| --- | --- | --- |
| Admissão | Autorizar a entrada após estabelecer o transporte | 5 s |
| Preparação | Cada participante carrega a cena LAN e a pista selecionada | 8 s |
| Autorização | Cada participante confirma que está preparado para trocar de cena | 5 s |
| Troca de cena | Cada participante confirma que a pista e a grade estão montadas | 8 s |

O transporte tem seu próprio prazo de conexão de 10 s. O início fecha novas admissões. Falhas na preparação ou na autorização reabrem a sala e limpam a prontidão. Se a troca de cena já começou e alguém falhar, a sessão é encerrada. A publicação da fase `RACING` libera a montagem da grade complementar de IA. Após o ACK de todos os clientes, o host executa a contagem regressiva; só no `VAI!` libera a física. Veja [corrida LAN completa](lan_full_race.md).

## Corrida LAN

`lan_race.tscn` usa `LanRace` para montar a pista escolhida e instanciar os karts do catálogo nos marcadores de largada. Cada slot corresponde a um marcador e cada kart mantém o ID do participante no ENet durante a sessão. A cena mantém somente a câmera ligada ao kart local e lê as mesmas ações de direção, aceleração e freio usadas pelo jogo. O host aplica `Kart.set_controls` aos karts antes do passo de física. As réplicas reutilizam sprites e apresentação do motor com a física e as formas de colisão desativadas.

`MultiplayerSpawner` automatizaria a replicação do ciclo de vida dos nós. A lista confirmada pelo lobby já fornece os dados para montar a grade em cada instância e autoriza as remoções. `MultiplayerSynchronizer` automatizaria a replicação de propriedades. Com snapshots via RPC, a cena valida a amostra inteira, verifica a sessão e a revisão da lista e controla o horário de apresentação de cada kart.

O cliente envia sala, início, sequência e dois eixos em uma RPC `unreliable_ordered`. O host identifica o participante pelo remetente do ENet, valida a sessão, a sequência inteira crescente e os eixos finitos em `[-1, 1]`. Cada remetente tem sua própria cota. Quando o último comando aceito vence, os eixos voltam a zero.

O host envia snapshots de movimento em uma RPC `unreliable` após o passo de física. Cada snapshot contém sessão, revisão da lista, horário monotônico e posição, rotação, velocidade e controles dos karts ativos. O cliente valida os IDs, o horário, o formato e os valores antes de guardar os dados. A apresentação interpola até 32 amostras por kart e mantém o último estado recebido quando faltam amostras mais recentes.

| Configuração da cena LAN | Valor padrão do perfil A |
| --- | ---: |
| Frequência de envio dos controles | 60 Hz |
| Frequência de envio dos snapshots | 30 Hz |
| Buffer dos karts remotos | 100 ms |
| Buffer do kart local no cliente | 33 ms |
| Expiração do último controle aceito | 250 ms |
| Cota por remetente | 90 mensagens/s, com rajada de 12 |

Os parâmetros permanecem configuráveis na cena LAN. O comparativo, o teste prolongado e a validação manual final do perfil A estão no [registro da issue #52](lan_profiles.md).

Ao sair um cliente, o host publica uma nova revisão confiável da lista. Cada instância retira o kart da pista e descarta os dados de apresentação correspondentes. A chegada de quem já terminou permanece na classificação final; quem abandona antes de terminar deixa a classificação. Os snapshots de revisões antigas são descartados e a corrida continua para os participantes restantes. **Esc** encerra a participação local e retorna ao menu LAN. Se o host sair, os demais retornam ao menu após receberem o encerramento ou após o prazo de detecção do ENet. Uma nova sala começa com novos IDs de sala e de início e com os buffers vazios.

## Testes headless

A suíte local usa Godot, Python 3 e os recursos do projeto já importados. Na raiz do worktree, passe o caminho do executável do Godot. No Windows, use o executável nativo sem o sufixo `_console` para abrir os processos em paralelo.

```powershell
python -B -X utf8 tests/multiplayer/run_lobby_tests.py --godot 'C:/caminho/para/Godot.exe'
python -B -X utf8 tests/multiplayer/run_lan_race_tests.py --godot 'C:/caminho/para/Godot.exe' --suite headless
```

| Cenário verificado em Windows com Godot 4.7.2 | Resultado |
| --- | --- |
| Salas com 2 a 6 participantes, tentativa de sétimo, sincronização de slots e karts, karts repetidos, prontidão, permissões, pedidos inválidos e início com seis | Passou |
| Validação de nomes, tipos, versão e identificadores, além de timeout de admissão no cliente e no host | Passou |
| Timeouts de preparação, autorização e confirmação da troca de cena | Passou |
| Queda abrupta do host, liberação da sessão, reentrada, início com dois e bloqueio de novas entradas durante a corrida | Passou |
| Navegação pelo botão Multiplayer, retorno, Options, início single-player, câmera e movimento do kart com a rede inativa | Passou |
| Formulário de entrada com porta padrão e alternativa, colagem de IPv4 e validação de endereço e porta ao conectar | Passou |
| Prioridade do primeiro comando do menu com mouse e teclado, repetições, tentativa de sair, retorno das opções e recuperação após falha ou cancelamento | Passou |
| Grade com seis karts, barreira sem movimento, controles independentes e simultâneos, saídas de seis até dois, queda de cliente e reuso da sessão | Passou |
| Aceleração, freio, direção, colisões entre karts e com a pista, convergência das réplicas, rejeição de comandos e snapshots inválidos ou obsoletos e retorno após queda do host | Passou |

O Godot CI executa a importação e validação do projeto e o smoke test da cena principal. A integração da suíte multiplayer ao GitHub Actions fica como melhoria futura.

Na corrida headless com o perfil anterior, o cliente voltou ao menu 7,1 s após o processo do host ser encerrado à força, com o prazo padrão de detecção do ENet.

## Testes gráficos automatizados

Use `--suite graphical` com o mesmo comando da suíte LAN. Duas janelas renderizaram pista e karts, mantiveram uma câmera local por janela e passaram pelos testes de movimento e colisão. O teste verifica o estado da apresentação do motor. A avaliação da escuta fica no roteiro manual.

## Testes com rede simulada

Use `--suite impaired` para executar duas instâncias headless atrás de um proxy UDP local. O proxy aplica atraso entre 45 e 75 ms por sentido e descarte aleatório com probabilidade configurada de 12%. Por causa da variação de atraso, datagramas também podem chegar fora de ordem.

Com o perfil anterior, o início sincronizado, o movimento, as colisões e a convergência passaram com 918 datagramas entregues e 129 descartados.

## Responsividade medida

O teste injeta o comando de acelerar e mede o tempo até o primeiro deslocamento de pelo menos 0,1 pixel no espaço da pista. A execução gráfica registra a primeira imagem renderizada com esse deslocamento. As execuções headless registram a atualização da cena. Cada célula resume sete tentativas com o perfil anterior em uma única máquina com Windows e Godot 4.7.2.

| Execução | Host, mediana e faixa | Cliente, mediana e faixa |
| --- | --- | --- |
| Headless em loopback | 31,0 ms · 30,0–31,1 ms | 114,3 ms · 97,6–114,4 ms |
| Gráfica em loopback | 72,2 ms · 67,0–77,0 ms | 172,2 ms · 163,4–192,2 ms |
| Headless com rede simulada | 31,2 ms · 30,8–31,6 ms | 247,7 ms · 214,4–280,7 ms |

O cliente espera o próximo envio de controles, a simulação no host, o retorno de um snapshot e o buffer de apresentação. A sonda não mede o tempo do teclado e do monitor físicos. As observações sobre a sensação ao dirigir com o perfil A constam no [registro da validação manual final](lan_profiles.md#validação-manual-final-do-perfil-a).

## Limitação observada na física

No primeiro contato de um kart de ID de instância maior contra um de ID menor parado, o teste registrou contato sólido e impulso adicional de `0 px/s` no kart atingido. Com os papéis invertidos, o atingido foi deslocado. A rotina compartilhada `_resolve_kart_collision` em `kart.gd` encerra o tratamento do impulso quando o kart que detectou o contato tem o ID maior.

## Validação manual confirmada

- O mantenedor aprovou a identidade visual e a organização do menu, dos formulários e do lobby, incluindo os refinamentos de endereços do host, prontidão e hierarquia dos botões.
- O mantenedor confirmou que o endereço completo copiado no lobby preenche corretamente **IP do host** e **Porta UDP** ao ser colado no formulário de entrada.
- Em Linux com Godot 4.7.2 Stable, duas instâncias no mesmo computador foram executadas pelo Editor. O host criou a sala, o cliente entrou e ambos apareceram no lobby.
- A saída do cliente pelo Esc, a reconexão e o encerramento pelo host foram aprovados. Ambos retornaram aos respectivos menus. Ao fechar abruptamente o host, o cliente voltou quase instantaneamente ao menu; nenhum tempo exato foi registrado.
- F07 permanece `PARCIALMENTE VALIDADO` em uma corrida local com dois humanos usando teclado em uma instância e controle físico PS4 na outra. Não há registro explícito de três voltas sem IA, largada sincronizada, ultrapassagens observadas, HUD e minimapa corretos e mesma ordem nos dois painéis finais.
- F08 permanece `PARCIALMENTE VALIDADO` em uma corrida local com dois humanos e quatro IAs que terminou sem travamentos e apresentou classificação coerente. Não há registro explícito de três voltas, largada sincronizada, ultrapassagens observadas, HUD e minimapa corretos e mesma ordem nos dois painéis finais.
- Coleta, óleo, Guaxinim, escudo e efeitos sonoros foram aprovados localmente.
- F11 está `PARCIALMENTE VALIDADO`: somente o fechamento abrupto do host foi observado localmente; o cliente voltou quase instantaneamente ao menu, sem medição exata. Saída voluntária e queda de rede, com suas três repetições, não foram realizadas.
- F12 está `NÃO EXECUTADO`: o teste de limpeza de estado entre partidas não foi realizado. A ausência de revanche é uma limitação separada, fora do MVP.
- F14 está `PARCIALMENTE VALIDADO`: teclado, analógico, D-pad, Enter e gamepad na corrida funcionaram; X e outros botões de confirmação não confirmam opções no PS4.
- F16 está `PARCIALMENTE VALIDADO`: a sessão com seis participantes durou aproximadamente 3–4 minutos, sem travamento ou queda perceptível, mas ficou abaixo do mínimo de 10 minutos.
- Após os resultados, somente `ENCERRAR SALA` fica disponível. Não é possível iniciar outra corrida na mesma sala; ao encerrar, ambos retornam aos menus. A ausência de revanche está fora do MVP e é registrada separadamente de F12.

O mantenedor aprovou a corrida LAN com o perfil A. Os resultados que confirmou individualmente constam no [registro da validação manual final](lan_profiles.md#validação-manual-final-do-perfil-a). O roteiro abaixo permanece como referência. Os resultados por resolução seguem sem confirmação individual, e o teste entre computadores físicos continua pendente na issue #55.

## Roteiro de revisão manual

1. No editor, abra **Debug → Customize Run Instances…**, habilite **Enable Multiple Instances** e escolha duas instâncias. Rode com **F5**. Na primeira, abra **Multiplayer → Criar sala** e use a porta `7000`. Na segunda, abra **Multiplayer → Entrar na sala**, informe outro nome, `127.0.0.1` e a mesma porta.
2. Confira nas duas janelas os seis slots, `2/6`, quatro vagas e marcações **HOST**, **VOCÊ**, **PRONTO** e **SELECIONANDO**. No host, selecione o IPv4 e a porta no campo ou use **Copiar**. Abra **Outros endereços** quando houver mais de um IPv4. As categorias são indicativas. Confirme com o cliente qual adaptador está conectado à rede usada. Experimente porta inválida, endereço inválido e **Cancelar** durante uma tentativa de conexão.
3. Alterne o kart com as setas da tela ou **A/D**. Confira os sprites, o pódio, o holofote e as barras **VEL**, **ACE** e **CTR**. Use **Tab** e **Enter** para navegar e confirmar, e **Esc** para voltar ou sair. Verifique que o cliente recebe a pista selecionada e que **Iniciar partida** aparece apenas para o host.
4. Marque os dois jogadores como prontos e confira que **Iniciar partida** fica amarelo para o host. Use **Cancelar prontidão** e confira o bloqueio de início. Troque o kart de quem estava pronto e confira que a prontidão dele é limpa. Marque os dois novamente e inicie pelo host. Confira nas duas janelas a pista, os dois karts escolhidos e a grade de largada.
5. Alterne o foco entre as janelas. Use **W** ou **↑** para acelerar, **S** ou **↓** para frear e **A/D** ou **←/→** para virar. Verifique que apenas o kart da janela focada responde e que a câmera o acompanha. Faça uma colisão entre karts e outra contra a pista. Compare o movimento do host e do cliente e escute o motor nas duas janelas.
6. Pressione **Esc** no cliente. Confira o retorno ao menu LAN e a remoção do kart no host. Pressione **Esc** no host, crie outra sala e reconecte o cliente. Em uma nova corrida, encerre apenas o processo do host e aguarde a mensagem de desconexão no cliente. Abra o single-player e confirme a direção e a câmera.
7. Revise o menu, os formulários e o lobby em **1280×720** e **1920×1080**. Confira legibilidade, foco de teclado, espaçamento e ausência de cortes nos estados de erro.

O teste entre computadores físicos está pendente na issue #55. Para essa etapa, use o IPv4 do adaptador do host conectado à mesma LAN do cliente, que pode aparecer entre vários endereços listados. A porta UDP escolhida precisa estar acessível entre os dispositivos.
