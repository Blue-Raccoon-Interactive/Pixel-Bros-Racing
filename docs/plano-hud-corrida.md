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
