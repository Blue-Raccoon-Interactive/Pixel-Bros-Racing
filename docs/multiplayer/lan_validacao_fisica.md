# Validação física da LAN — issue #55

**Situação: validação local parcialmente concluída; testes físicos pendentes.** Foram realizados
testes manuais em duas instâncias no mesmo computador. Esses resultados não substituem a
validação entre computadores físicos. Preencha o [modelo de registro](evidencias/lan-fisica/modelo_registro.md)
a cada sessão e só marque os critérios físicos com evidência obtida em dispositivos distintos.

## Ambiente desta validação local

- Sistema: Linux.
- Godot: 4.7.2 Stable.
- Execução: Godot Editor.
- Instâncias: duas no mesmo computador.
- Controles: teclado e controle físico PlayStation 4.
- IPv4 LAN informado: `192.168.1.18`.

Não há segundo computador disponível. Portanto, comunicação entre computadores, firewall real
entre dispositivos e comportamento real de dispositivos na LAN continuam pendentes.

## 1. Como hospedar e conectar por IP

### Pré-requisitos

- Todos os computadores na **mesma rede local** (mesma sub-rede, sem VPN ativa) e com a **mesma build**.
  A admissão compara o protocolo LAN (`PROTOCOL_VERSION` em `scripts/network/lobby_manager.gd`, hoje **8**) e
  rejeita builds incompatíveis. Anote o commit de cada máquina.
- O host precisa liberar a **porta UDP** escolhida (padrão **7000**) no firewall. O cliente só faz conexões de saída.
- Evite redes de convidados e Wi-Fi com isolamento de dispositivos: elas bloqueiam o tráfego entre computadores.

### Host

1. Descubra o IPv4 do adaptador ligado à LAN (Windows: `ipconfig`; Linux: `ip -4 addr` ou
   `python tests/multiplayer/lan_udp_check.py info`). Ignore `127.x.x.x` e `169.254.x.x`.
2. No jogo, abra **Multiplayer → Criar sala**, informe o nome e a porta (padrão `7000`).
3. No lobby, copie o IPv4 e a porta com **Copiar**. Se houver mais de um IPv4, abra **Outros endereços**
   e confirme com o cliente qual adaptador está na rede em uso.

### Cliente

1. Abra **Multiplayer → Entrar na sala**.
2. Informe o nome, o **IP do host** e a **Porta UDP** (colar o endereço completo copiado do host preenche os dois campos).
3. Aguarde o lobby. O contador deve mostrar `2/6` nas duas máquinas.

### Se não conectar

| Sintoma | Causa provável | O que fazer |
| --- | --- | --- |
| Tempo esgotado (cerca de 10 s) | Firewall do host, isolamento da rede ou IP errado | Rodar o diagnóstico UDP (seção 2) e conferir o IPv4 |
| Falha imediata | IP inválido, porta fora de 1–65535 ou build incompatível | Conferir os campos e o commit das duas máquinas |
| Erro ao criar a sala | Porta já em uso (outra sala, outro programa) | Fechar a outra instância ou trocar a porta |
| Sala cheia (6/6) | Limite de seis participantes | Liberar uma vaga; o sétimo recebe falha genérica ou timeout |

## 2. Preparação do ambiente

### Firewall (somente no host)

Windows, PowerShell como administrador (regra restrita à rede privada; remova ao final):

```powershell
New-NetFirewallRule -DisplayName "Pixel Bros Racing LAN" -Direction Inbound -Protocol UDP -LocalPort 7000 -Action Allow -Profile Private
Remove-NetFirewallRule -DisplayName "Pixel Bros Racing LAN"
```

Linux com `ufw` (ou `firewalld`):

```bash
sudo ufw allow 7000/udp
sudo ufw delete allow 7000/udp
sudo firewall-cmd --add-port=7000/udp      # temporária, ativa até recarregar
sudo firewall-cmd --remove-port=7000/udp   # remover a regra temporária agora
sudo firewall-cmd --reload                 # confirmar a remoção ao recarregar
```

Para o teste **F02**, repita a conexão com a regra removida e depois com ela ativa.

### Diagnóstico UDP sem o jogo

Antes de culpar o jogo, valide a rede. Feche o jogo e qualquer sala (a porta não pode estar em uso). Requer Python 3.

```bash
# no computador que será o host
python tests/multiplayer/lan_udp_check.py server --port 7000
# no outro computador
python tests/multiplayer/lan_udp_check.py client --host <IPv4 do host> --port 7000 --count 50
```

- `RESULTADO: OK`: o diagnóstico comprovou a troca de pacotes UDP nessa porta, mas não valida todos os aspectos da comunicação do jogo. Ainda podem existir problemas de configuração da sala, compatibilidade de protocolo ou comunicação da aplicação.
- `FALHA (silêncio)`: firewall, isolamento de dispositivos ou IP errado.
- `FALHA (conexão recusada)`: a máquina cliente recebeu uma indicação de porta inacessível,
  possivelmente por resposta ICMP. Isso pode indicar que nada escuta na porta ou outra condição
  intermediária; não prova isoladamente que o host foi alcançado como máquina nem toda a conectividade.
- `PARCIAL`: perda de pacotes (anote o percentual; costuma indicar Wi-Fi ruim).

Diagnóstico UDP realizado nesta validação local:

- Destino: loopback `127.0.0.1`.
- Porta: `18765`.
- 50 pacotes enviados e 50 recebidos.
- Perda: `0%`.
- RTT médio aproximado: `0,4 ms`.
- Resultado: `OK`.

**Limitação:** este teste comprova apenas a troca UDP no loopback da mesma máquina. Ele não
comprova comunicação entre computadores físicos nem valida o firewall entre dispositivos da LAN.

Anexe a saída ao registro da sessão.

## 3. Roteiros de teste

Registre em cada teste: resultado (**Aprovado / Reprovado / Bloqueado / Não executado**), evidência e observações.
Use o número de computadores disponível (2 a 6) e marque o que não pôde ser feito como **Não executado**, nunca como aprovado.

| ID | Cenário | Esperado | Critério da issue |
| --- | --- | --- | --- |
| F01 | Host cria sala; cliente entra por IPv4 e porta em outro computador | `2/6` nas duas máquinas; nomes, HOST/VOCÊ corretos | Conexão entre dois computadores físicos |
| F02 | Firewall do host bloqueando a porta, depois liberada | Bloqueio: erro claro ou timeout, sem travar. Liberado: conecta | Firewall UDP |
| F03 | IP errado, porta errada, **Cancelar** durante a tentativa | Mensagem de erro e retorno ao menu sem travar | Conexão |
| F04 | Cliente sai do lobby (**Esc**) e entra de novo | Vaga liberada no host e reconexão ao lobby | Saída e reconexão |
| F05 | Falha do cliente no lobby (encerrar o processo ou desligar a rede) | Host libera a vaga; novo cliente consegue entrar | Reconexão ao lobby após falha |
| F06 | Host encerra a sala no lobby | Clientes voltam ao menu | Host sai e clientes voltam ao menu |
| F07 | Corrida completa de 3 voltas, **sem IA**, pilotando à mão | Largada sincronizada, ultrapassagens observadas, HUD e minimapa corretos, **mesma ordem** nos dois painéis finais | Corrida completa; resultados coerentes |
| F08 | Igual ao F07 com **PREENCHER COM IA = SIM** | IA aparece na largada, corre e termina; ultrapassagens observadas, HUD e minimapa corretos e **mesma ordem** nos dois painéis finais; só o host simula | Corrida completa; resultados coerentes |
| F09 | Repetir F07 com 3, 4 e 6 participantes (conforme disponibilidade) | Sem erros impeditivos; resultados iguais | Testar 2 a 6 participantes |
| F10 | Cliente sai durante a corrida, antes e depois de terminar | Corrida segue; quem saiu antes some da classificação; quem terminou mantém o resultado | Saída durante a partida |
| F11 | Host sai ou cai durante a corrida (veja a seção 4) | Clientes voltam ao menu; tempo medido | Host sai e clientes voltam ao menu |
| F12 | Nova partida após uma corrida (itens e armadilhas na pista) | Pista e estado limpos | Estados temporários limpos |
| F13 | Itens: coleta concorrente, uso, escudo, Guaxinim, áudio | Conforme o checklist de [lan_full_race.md](lan_full_race.md#checklist-de-validação-manual-necessário-antes-do-merge) | Regressão dos itens (#54) |
| F14 | Menu local no host e no cliente, opções, remapeamento, gamepad físico | Simulação continua; comandos locais neutralizados no modal | Menu e controles |
| F15 | Regressão **single-player**: 3 voltas, resultados, tentar novamente, menu | Sem diferença em relação à versão anterior | Single-player preservado |
| F16 | Sessão prolongada (10 min ou mais) com 4 a 6 participantes e itens | Sem travamentos; registrar CPU e memória do processo do Godot | Evidências de estabilidade |

### Dicas de execução

- **F07 e F08:** o cliente envia os comandos e o host simula. Compare as duas telas no final (ordem, nomes, quantidade de voltas) e fotografe ou capture as duas.
- **F09:** com menos computadores, registre quantos participantes foram realmente testados.
- **F14:** confirme que abrir as opções no host não pausa os outros pilotos.
- **F16:** meça a CPU do processo real do jogo (Gerenciador de Tarefas ou `top`), não do iniciador de console.

## 4. Medir o tempo de retorno após queda do host (F11)

A issue não define um limite para a detecção da queda do host. Nesta sessão não houve medição exata:
registre os tempos reais quando as variantes forem realizadas e leve o resultado à equipe.

1. Grave a tela do cliente com um relógio ou cronômetro visível na imagem (ou use a gravação com marcação de tempo).
2. Em uma corrida em andamento, provoque a falha em cada uma destas variantes, **3 repetições cada**:
   - **Saída voluntária:** **Esc** no host (ou encerrar a sala).
   - **Processo encerrado:** `taskkill /F /IM <executável>` (Windows) ou `kill -9 <pid>` (Linux).
   - **Queda de rede:** desligar o Wi-Fi ou desconectar o cabo do host.
3. **T0** = instante da falha. **T1** = instante em que o menu aparece no cliente. Anote `T1 − T0` e a mensagem exibida.
4. Registre também o comportamento nos clientes que ficam: o jogo trava, mostra aviso, volta ao menu ou a um lobby?

## 5. Evidências e registro de falhas

- Crie a pasta `docs/multiplayer/evidencias/lan-fisica/AAAA-MM-DD/` e guarde prints, vídeos curtos, saídas do diagnóstico UDP e logs.
- Nomeie por teste: `F07_host.png`, `F07_cliente.png`, `F11_cliente.mp4`, `udp_check_cliente.txt`.
- Logs do jogo: se o registro em arquivo estiver ativo, ficam em `user://logs/` (Linux:
  `~/.local/share/godot/app_userdata/<nome do projeto>/logs/`; Windows: `%APPDATA%\Godot\app_userdata\<nome do projeto>\logs\`).
  Caso contrário, abra o executável por um terminal e redirecione a saída para um arquivo.
- Cada falha vai na tabela do modelo de registro, com passos, esperado, obtido e evidência. Falhas que impedem a corrida
  completa viram issue separada, vinculada à #55.

## 6. Critérios de aceite × evidências

| Critério | Testes | Situação |
| --- | --- | --- |
| Checklist de testes registrado | Modelo de registro preenchido | Registro local atualizado; testes físicos pendentes |
| Corrida LAN completa sem erros impeditivos | F07, F08, F09 | F07 parcialmente validado em teste local; F08 parcialmente validado em teste local; F09 não executado na faixa completa |
| Host sai e clientes voltam ao menu | F06, F11 | F06 aprovado localmente; F11 parcialmente validado apenas pelo fechamento abrupto do host, sem tempo medido |
| Resultados coerentes | F07, F08, F09, F10 | F07 parcialmente validado localmente; F08 parcialmente validado localmente; F09 e F10 não executados |
| Limitações documentadas | Seção 7 | Atualizado com pendências físicas e sem precisão inventada para detecção da queda |
| Conexão entre dois computadores físicos (sala, IPv4 e porta UDP, saída, reconexão, encerramento pelo host) | F01, F02, F04, F05, F06 | Não executado em computadores físicos; F04 e F06 aprovados em duas instâncias locais |

### Resultados registrados desta sessão local

- **Lobby e corrida:** duas instâncias simultâneas. O host criou a sala, o cliente entrou e ambos
  apareceram no lobby. Foi observada uma corrida concluída normalmente com dois jogadores humanos,
  teclado em uma instância e gamepad físico na outra. F07 permanece **PARCIALMENTE VALIDADO**: o
  registro não comprova explicitamente três voltas sem IA, largada, HUD, ultrapassagens e comparação
  da classificação nos dois painéis finais.
- **Desconexões:** saída do cliente pelo Esc e reconexão foram aprovadas em duas instâncias locais;
  o encerramento pelo host também foi aprovado e ambos retornaram aos respectivos menus. Ao fechar
  abruptamente o processo do host, o cliente retornou quase instantaneamente ao menu. F11 está
  **PARCIALMENTE VALIDADO**: somente essa variante foi observada, sem medição exata. Saída voluntária
  com três repetições e queda de rede ainda não foram realizadas.
- **Corrida com IA:** dois humanos e quatro IAs participaram; a corrida terminou sem travamentos
  e a classificação foi coerente. F08 permanece **PARCIALMENTE VALIDADO**: não há registro explícito
  de três voltas, largada, HUD, minimapa e comparação da classificação nos dois painéis finais.
- **Itens:** coleta, óleo, Guaxinim, escudo e efeitos sonoros funcionaram. Resultado: **Aprovado**.
- **F14:** navegação por teclado, foco pelo analógico e D-pad, confirmação com Enter e gamepad
  durante a corrida funcionaram. O botão X do controle PS4 e outros botões de confirmação não
  confirmam opções. Situação: **PARCIALMENTE VALIDADO**.
- **F16:** seis participantes (dois humanos e quatro IAs), duração aproximada de 3–4 minutos,
  sem travamentos, queda perceptível de desempenho, desconexão inesperada ou crescimento
  perceptível de memória. Situação: **PARCIALMENTE VALIDADO**, pois o roteiro exige pelo menos
  10 minutos. Após uma corrida, os resultados oferecem somente `ENCERRAR SALA`; não é possível
  iniciar outra corrida na mesma sala. Ao encerrar, ambos retornam aos menus. A revanche está fora
  do MVP e não foi implementada.
- **Loopback UDP:** 50/50 pacotes, 0% de perda e RTT médio aproximado de 0,4 ms na porta 18765.
  Resultado: OK. Não substitui os testes físicos pendentes.

## 7. Limitações conhecidas

Origem: documentação existente e testes locais desta sessão. Confirme ou corrija cada item depois dos testes físicos.

- Não há segundo computador disponível nesta validação. Os testes físicos de comunicação entre
  dispositivos, firewall da LAN e comportamento real entre máquinas permanecem não executados.
- F14 permanece parcialmente validado: X e outros botões de confirmação do controle PS4 não
  confirmam opções. Navegação por teclado, analógico e D-pad foi validada localmente.
- F16 permanece parcialmente validado: a sessão durou aproximadamente 3–4 minutos, abaixo do
  mínimo de 10 minutos definido pelo roteiro.
- F12 permanece não executado: o teste de limpeza de estado entre partidas não foi realizado.
  A ausência de revanche é uma limitação separada, fora do MVP.

- **Reconexão durante a corrida** está fora do MVP. Quem sai volta ao menu e entra de novo pelo lobby.
- **Internet pública, matchmaking, servidor dedicado, migração de host e revanche automática** estão fora desta etapa.
- **Máximo de seis participantes.** Em sala cheia, o cliente recebe falha genérica ou tempo esgotado.
- **Builds incompatíveis são rejeitadas** (protocolo LAN 8).
- **Redes com isolamento de dispositivos** (convidados, alguns Wi-Fi públicos) impedem a conexão; a porta UDP precisa estar liberada no host.
- **Assimetria de colisão entre karts** observada no primeiro contato (ver [lobby.md](lobby.md#limitação-observada-na-física)), tratada em issue independente.
- **Testes automatizados** usam travessia determinística de checkpoints e entradas simuladas: não equivalem à pilotagem humana nem à rede física.
- **Memória em sessões prolongadas com itens** pode crescer; o crescimento não foi descartado.
- **Resultados parciais** enquanto houver pilotos ativos.

## 8. Checklist para colar na issue

- [ ] F01–F06: conexão, firewall, saída e reconexão, encerramento pelo host (2 computadores físicos)
- [ ] F07–F09: corrida completa conduzida à mão, com e sem IA, com 2 a 6 participantes
- [ ] F10–F11: saída de cliente e queda do host, com tempos medidos
- [ ] F12–F14: nova partida limpa, itens, menu local e gamepad (F14 parcialmente validado)
- [ ] F15: regressão single-player
- [ ] F16: sessão prolongada de pelo menos 10 minutos com CPU e memória do processo real (parcialmente validado)
- [ ] Evidências anexadas e falhas registradas
- [ ] Seção de limitações revisada com base nos resultados físicos
