# Conexão multiplayer LAN

`NetworkManager` é o Autoload da issue #50. A cena de teste usa `/root/NetworkManager` e exibe até 120 eventos na interface. A sessão começa em `OFFLINE`. O jogo abre a rede quando alguém cria uma sala ou tenta conectar.

## Teste no editor

1. Abra o projeto do worktree `feature/50-lan-connection` no Godot e aguarde a importação.
2. Abra `res://scenes/tests/lan_connection_test.tscn` e mantenha a cena ativa.
3. Em **Debug → Customize Run Instances…**, habilite **Enable Multiple Instances**, selecione duas instâncias e deixe os argumentos vazios. Pressione **F6** para executar a cena ativa.
4. Na primeira instância, use a porta `7000` e clique em **Criar sala**. Na segunda, use `127.0.0.1` e a mesma porta e clique em **Conectar**.
5. Confira `2/6 jogadores` nas duas instâncias. Saia pelo cliente para conferir se a vaga foi liberada. Reconecte e encerre a sala pelo host para confirmar que o cliente volta a `OFFLINE`.

Para testar em dois computadores, execute essa mesma cena em cada máquina conectada à mesma LAN. Em Windows, use `ipconfig` para identificar o IPv4 do adaptador conectado do host. No cliente, informe o IPv4 do host e a mesma porta UDP. Redes de convidados podem isolar os dispositivos.

## Teste pelo terminal

Com os recursos já importados, abra dois terminais na raiz do worktree. Substitua `godot` pelo caminho do executável, se necessário.

```powershell
godot --headless --path . --scene res://scenes/tests/lan_connection_test.tscn -- lan-host 7000 30
godot --headless --path . --scene res://scenes/tests/lan_connection_test.tscn -- lan-join 127.0.0.1 7000
```

O argumento final opcional controla o tempo em segundos antes de sair da sessão. Se fornecido, deve ser um número finito maior que zero. Sem esse argumento, o processo pode permanecer ativo até uma falha, o encerramento da sessão ou o fechamento manual. Retire `--headless` para abrir a interface.

O host registra `LAN HOST UDP 7000` e `LAN JOIN` para cada cliente. O cliente registra `LAN CONNECTED` ao conectar e `LAN ENDED` quando a sessão termina. O limite de seis pode ser testado conectando cinco clientes e tentando adicionar mais um enquanto os demais estão conectados.

## Gerenciador

- `host_game(port)` abre um servidor ENet sobre UDP. O host tem ID `1` e aceita até cinco clientes.
- `join_game(ip, port)` valida um IP literal e inicia uma tentativa assíncrona. O retorno `OK` indica que a tentativa foi iniciada. O resultado final chega por sinal. O prazo padrão de 10 segundos pode ser ajustado em `connection_timeout_seconds`.
- `leave_game()` fecha o peer. O gerenciador também libera o peer ao perder o host, ao falhar uma tentativa e ao sair da árvore.
- O nó assina os sinais da `MultiplayerAPI` ao entrar na árvore e remove as inscrições ao sair. Ao sair, volta a `OFFLINE`. A lista de IDs é derivada da API local.
- Em uma sala cheia, o ENet impede a entrada. O cliente pode receber uma falha genérica ou chegar ao timeout.
- O Autoload mantém o estado da sessão durante trocas de cena. A cena de teste lê o estado e observa os sinais da instância global.

Referências do Godot. [ENetMultiplayerPeer](https://docs.godotengine.org/en/stable/classes/class_enetmultiplayerpeer.html), [MultiplayerAPI](https://docs.godotengine.org/en/stable/classes/class_multiplayerapi.html) e [Autoloads](https://docs.godotengine.org/en/latest/tutorials/scripting/singletons_autoload.html).

## Resultados da integração

Validação em Windows com Godot 4.7.2 e processos headless.

| Cenário | Resultado observado |
| --- | --- |
| Loopback em `127.0.0.1:7000` | Host e cliente exibiram `2/6`. Na revisão final, o loopback foi repetido na porta `17364` e o cliente voltou a `OFFLINE` quando o host encerrou a sala. |
| Capacidade em `17050` | O host chegou a `6/6`. O sétimo participante ficou fora da sala e recebeu timeout. Uma saída liberou vaga para outro cliente. |
| Porta ocupada e porta sem host | A segunda sala na porta ocupada recebeu erro. A tentativa sem host voltou a `OFFLINE` após o timeout. |
| Encerramento voluntário e abrupto | O cliente detectou o fim da sessão e voltou a `OFFLINE`. |
| Troca de cenas durante sessão ativa | A cena de teste foi substituída por uma cena vazia e aberta novamente. O ID do Autoload e a lista de peers permaneceram iguais, com um gerenciador e uma assinatura da interface após a troca. |
| Remoção e reinserção do gerenciador | O nó voltou a `OFFLINE`, liberou o peer e removeu suas inscrições. Ao voltar, instalou uma única inscrição e reutilizou a porta em 30 ciclos de abertura e encerramento. |
| Histórico e duração de teste | O histórico manteve os 120 eventos mais recentes. As durações inválidas e não finitas foram rejeitadas. Uma duração de `0.2` segundo abriu e encerrou a sala. |
| Single-player | O Autoload permaneceu `OFFLINE` com o peer offline no menu, na seleção de kart, na contagem regressiva, na largada e durante a aceleração do kart. O deslocamento observado foi de 234,3 pixels no worktree e na cópia de develop. |

A execução headless da corrida emitiu o diagnóstico de renderização de texto "Parameter fd is null" e avisos de recursos de áudio ainda em uso ao sair, tanto no worktree quanto na cópia de develop. A quantidade de objetos retidos variou entre as execuções. Os logs dos testes de conexão e troca de cena não apontaram recursos ENet retidos.

## Validação manual e teste entre dispositivos

O teste entre dois computadores físicos na mesma LAN foi transferido para a [issue #55](https://github.com/Blue-Raccoon-Interactive/Pixel-Bros-Racing/issues/55), pois não há dois computadores disponíveis na mesma rede para esta etapa. O teste não foi executado e não tem resultado de aprovação. O loopback com dois processos no mesmo computador foi validado em modo headless.

| Teste manual | Situação |
| --- | --- |
| Conexão visual entre duas instâncias pelo editor | Aprovado pelo mantenedor. As duas instâncias conectaram sem problemas. |
| Corrida single-player completa | Aprovado pelo mantenedor. A corrida foi concluída normalmente. |
