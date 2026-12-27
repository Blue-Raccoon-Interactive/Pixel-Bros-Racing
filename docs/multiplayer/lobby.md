# Lobby multiplayer LAN

No menu principal, abra **Multiplayer → Criar sala** ou **Multiplayer → Entrar na sala**. Uma sala aceita de dois a seis participantes para iniciar, incluindo o host. A porta UDP padrão é `7000`. Os nomes aceitam de 1 a 16 caracteres, com letras, números, espaços internos, ponto, hífen ou sublinhado.

O botão **Copiar** do host inclui o endereço e a porta. Ao colar `IPv4:porta` em **IP do host**, o formulário preenche os dois campos. Um endereço inserido sem porta mantém o valor atual de **Porta UDP**.

## Arquitetura

- `LobbyManager` é um Autoload que usa o `NetworkManager` da issue #50 para abrir e fechar conexões ENet. O host mantém o estado da sala e publica snapshots completos com IDs de sala e de início, revisões, jogadores, slots, karts, pista, prontidão e fase.
- As RPCs são confiáveis. A admissão valida a versão do protocolo, o identificador do pedido e o nome de um peer conectado que aguarda entrada. Kart e prontidão usam o remetente informado pelo Godot e exigem uma sala aberta e um participante admitido. A confirmação de prontidão também exige a revisão da configuração e o kart atuais. Só o host publica snapshots ou autoriza o início.
- `LobbyCatalog` usa os karts e atributos existentes e cruza o catálogo de pistas com as cenas disponíveis e suas miniaturas. O Autódromo é a pista disponível. Karts podem ser escolhidos por mais de um jogador.
- `multiplayer_menu.tscn` contém os painéis de criação e entrada. `lobby.tscn` contém seis slots, seleção pessoal de kart e o painel da pista. As telas usam `UIPalette`, fonte, sprites e áudio do jogo, com escala proporcional a partir de 1280×720. A seleção single-player continua em `selection.tscn`.
- No menu principal, **Iniciar jogo**, **Multiplayer**, **Opções** e **Sair** compartilham o controle de navegação. A primeira ação válida bloqueia as demais até concluir a transição. Se o carregamento falhar, o menu reativa os botões e restaura o foco anterior.
- Entradas, saídas e mudanças de pista invalidam a prontidão de todos. A troca de kart invalida a prontidão do jogador que a fez. O host pode iniciar quando há pelo menos dois participantes e todos estão prontos. Ao sair ou perder a sessão, o lobby descarta jogadores, revisões, fase e dados da tentativa anterior.

## Início sincronizado

| Etapa | Confirmação | Prazo padrão no host |
| --- | --- | --- |
| Admissão | Autorizar a entrada após estabelecer o transporte | 5 s |
| Preparação | Cada participante carrega o recurso da cena de validação | 8 s |
| Autorização | Cada participante confirma que está preparado para trocar de cena | 5 s |
| Troca de cena | Cada participante confirma que a cena de validação está ativa | 8 s |

O transporte tem seu próprio prazo de conexão de 10 s. O início fecha novas admissões. Falhas na preparação ou na autorização reabrem a sala e limpam a prontidão. Se a troca de cena já começou e alguém falhar, a sessão é encerrada. Quando todos confirmam a troca, a cena de validação mostra a pista, a quantidade de participantes e os mesmos IDs de sala e início em todas as instâncias. A sincronização da corrida fica para uma etapa posterior.

Na fase `VALIDATION`, a contagem representa o grupo original que confirmou o carregamento. Se um cliente sair, ele volta ao menu LAN e os demais continuam vendo a contagem original, mesmo com menos conexões ativas. O gerenciamento de participantes ativos durante a corrida fica para as issues #52 e #53.

## Testes headless

A suíte local usa Godot, Python 3 e os recursos do projeto já importados. Na raiz do worktree, passe o caminho do executável do Godot. No Windows, use o executável nativo sem o sufixo `_console` para abrir os processos em paralelo.

```powershell
python -X utf8 tests/multiplayer/run_lobby_tests.py --godot 'C:/caminho/para/Godot.exe'
```

| Cenário verificado em Windows com Godot 4.7.2 | Resultado |
| --- | --- |
| Salas com 2 a 6 participantes, tentativa de sétimo, sincronização de slots e karts, karts repetidos, prontidão, permissões, pedidos inválidos e início com seis | Passou |
| Validação de nomes, tipos, versão e identificadores, além de timeout de admissão no cliente e no host | Passou |
| Timeouts de preparação, autorização e confirmação da troca de cena | Passou |
| Queda abrupta do host, liberação da sessão, reentrada, início com dois e bloqueio de novas entradas durante a validação | Passou |
| Navegação pelo botão Multiplayer, retorno, Options e início single-player com a rede inativa | Passou |
| Formulário de entrada com porta padrão e alternativa, colagem de IPv4 e validação de endereço e porta ao conectar | Passou |
| Prioridade do primeiro comando do menu com mouse e teclado, repetições, tentativa de sair, retorno das opções e recuperação após falha ou cancelamento | Passou |

O Godot CI executa a importação e validação do projeto e o smoke test da cena principal. A integração da suíte multiplayer ao GitHub Actions fica como melhoria futura.

## Validação manual confirmada

- O mantenedor aprovou a identidade visual e a organização do menu, dos formulários e do lobby, incluindo os refinamentos de endereços do host, prontidão e hierarquia dos botões.
- O mantenedor confirmou que o endereço completo copiado no lobby preenche corretamente **IP do host** e **Porta UDP** ao ser colado no formulário de entrada.

O roteiro abaixo permanece como referência. Os resultados por resolução e os demais cenários manuais ainda não têm confirmação registrada. O teste entre computadores físicos segue pendente na issue #55.

## Roteiro de revisão manual

1. No editor, abra **Debug → Customize Run Instances…**, habilite **Enable Multiple Instances** e escolha duas instâncias. Rode com **F5**. Na primeira, abra **Multiplayer → Criar sala** e use a porta `7000`. Na segunda, abra **Multiplayer → Entrar na sala**, informe outro nome, `127.0.0.1` e a mesma porta.
2. Confira nas duas janelas os seis slots, `2/6`, quatro vagas e marcações **HOST**, **VOCÊ**, **PRONTO** e **SELECIONANDO**. No host, selecione o IPv4 e a porta no campo ou use **Copiar**. Abra **Outros endereços** quando houver mais de um IPv4. As categorias são indicativas. Confirme com o cliente qual adaptador está conectado à rede usada. Experimente porta inválida, endereço inválido e **Cancelar** durante uma tentativa de conexão.
3. Alterne o kart com as setas da tela ou **A/D**. Confira os sprites, o pódio, o holofote e as barras **VEL**, **ACE** e **CTR**. Use **Tab** e **Enter** para navegar e confirmar, e **Esc** para voltar ou sair. Verifique que o cliente recebe a pista selecionada e que **Iniciar partida** aparece apenas para o host.
4. Marque os dois jogadores como prontos e confira que **Iniciar partida** fica amarelo para o host. Use **Cancelar prontidão** e confirme que o início fica indisponível. Troque o kart de um jogador pronto e confira que a prontidão dele é limpa. Marque os dois novamente e inicie pelo host. Compare os IDs nas duas telas de validação. Se houver uma terceira instância, tente entrar durante a validação e confira que ela permanece fora da sala.
5. Saia da sala pelo cliente e confira o retorno ao menu LAN. Encerre a sessão pelo host e crie uma nova sala. Reconecte o cliente e confira que os estados anteriores foram descartados. Volte ao menu principal, abra e feche Options e inicie uma corrida single-player.
6. Revise o menu, os formulários e o lobby em **1280×720** e **1920×1080**. Confira legibilidade, foco de teclado, espaçamento e ausência de cortes nos estados de erro.

O teste entre computadores físicos está pendente na issue #55. Para essa etapa, use o IPv4 do adaptador do host conectado à mesma LAN do cliente, que pode aparecer entre vários endereços listados. A porta UDP escolhida precisa estar acessível entre os dispositivos.
