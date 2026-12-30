# Registro de sessão — validação física da LAN (#55)

Copie este arquivo para `docs/multiplayer/evidencias/lan-fisica/AAAA-MM-DD/registro.md` e preencha uma vez por sessão.

## Sessão

| Campo | Valor |
| --- | --- |
| Data | |
| Responsáveis | |
| Commit / versão do jogo | Não registrado nesta sessão |
| Protocolo LAN | |
| Godot / tipo de build | 4.7.2 Stable; Godot Editor |
| Número de computadores | 1 máquina, com duas instâncias locais |
| Sistema operacional | Linux |
| Controles | Teclado e controle físico PS4 |
| IPv4 LAN | 192.168.1.18 |

## Máquinas

| Nome | Papel (host/cliente) | Sistema | CPU / RAM | Conexão (cabo/Wi-Fi) | IPv4 |
| --- | --- | --- | --- | --- | --- |
| Instância 1 | Host | Linux | Não informado | Instância local no mesmo computador | Não aplica |
| Instância 2 | Cliente | Linux | Não informado | Instância local no mesmo computador | Não aplica |

## Rede

| Campo | Valor |
| --- | --- |
| Roteador / ponto de acesso | Não informado |
| Rede de convidados ou isolamento ativo? | Não informado |
| Regra de firewall aplicada no host | Não registrado nesta sessão |
| Resultado do diagnóstico UDP | Loopback `127.0.0.1:18765`: 50 enviados, 50 recebidos, 0% perda, RTT médio aproximado 0,4 ms, OK. O resultado não representa comunicação entre computadores físicos. |

## Resultados por teste

Resultado: **Aprovado / Parcialmente validado / Reprovado / Bloqueado / Não executado**.

| ID | Resultado | Participantes | Evidência (arquivo) | Observações |
| --- | --- | --- | --- | --- |
| F01 | Não executado em computador físico | 2 instâncias locais | | Conexão local realizada, mas não substitui validação entre máquinas. |
| F02 | Não executado em computador físico | 2 instâncias locais | | Firewall real e comportamento entre dispositivos não testados. |
| F03 | Não executado | | | |
| F04 | Aprovado | 2 instâncias locais | | Cliente saiu pelo Esc, reconectou e apareceu no lobby. |
| F05 | Não executado | | | |
| F06 | Aprovado | 2 instâncias locais | | Host encerrou a sala; ambos voltaram aos respectivos menus. |
| F07 | Parcialmente validado | 2 humanos locais | | Corrida concluída normalmente com teclado em uma instância e PS4 na outra. Não há evidência registrada de três voltas sem IA, largada, HUD, ultrapassagens e comparação da classificação nos dois painéis finais. |
| F08 | Parcialmente validado | 2 humanos + 4 IAs | | IA participou normalmente; a corrida terminou sem travamentos e os resultados foram coerentes. Não há evidência registrada de três voltas, largada, HUD, minimapa e comparação da classificação nos painéis finais. |
| F09 | Não executado | | | Configurações completas de 3, 4 e 6 participantes não foram registradas. |
| F10 | Não executado | | | |
| F11 | Parcialmente validado | 2 instâncias locais | | Somente o fechamento abrupto do host foi observado; o cliente voltou quase instantaneamente ao menu, sem tempo exato. Saída voluntária com repetições e queda de rede não realizadas. |
| F12 | Não executado | | | Teste de limpeza de estado entre partidas não realizado. A ausência de revanche é limitação separada e fora do MVP. |
| F13 | Aprovado | 2 humanos locais | | Coleta, óleo, Guaxinim, escudo e efeitos sonoros funcionaram. |
| F14 | Parcialmente validado | 2 instâncias locais | | Teclado, analógico, D-pad, Enter e gamepad na corrida funcionaram. X e outros botões de confirmação não confirmam opções. |
| F15 | Não executado | | | |
| F16 | Parcialmente validado | 2 humanos + 4 IAs | | Aproximadamente 3–4 minutos; sem travamento, queda perceptível ou desconexão inesperada. Abaixo do mínimo de 10 minutos. |

## Tempo de retorno após queda do host (F11)

| Variante | Repetição | T0 (queda) | T1 (menu) | T1 − T0 (s) | Mensagem exibida | Observações |
| --- | --- | --- | --- | --- | --- | --- |
| Saída voluntária (Esc) | 0 de 3 | | | | | Não realizada. |
| Processo encerrado | 1 observação local | | | | | Observação informal do fechamento abrupto, sem medição exata. Não conta como validação completa da variante: as três repetições não foram realizadas. |
| Queda de rede | 0 de 3 | | | | | Não realizada. |

## Sessão prolongada (F16)

| Campo | Início | Fim |
| --- | --- | --- |
| CPU do processo do Godot (%) | Não medida | Não medida |
| Memória do processo (MB) | Não medida | Não medida; nenhum crescimento perceptível durante a observação. |
| Participantes / itens em uso | 6 participantes: 2 humanos + 4 IAs | Mesma configuração |
| Perdas, travamentos ou falhas de sincronização | Nenhuma perceptível | Nenhuma desconexão inesperada ou travamento |
| Duração aproximada | | 3–4 minutos |

## Falhas encontradas

| ID | Severidade (impeditiva / alta / média / baixa) | Teste | Passos | Esperado | Obtido | Evidência | Issue aberta |
| --- | --- | --- | --- | --- | --- | --- | --- |
| F14 | Média | Confirmação de opções com controle PS4 | Navegar pelas opções e tentar confirmar | X ou outro botão configurado confirma | X e outros botões de confirmação não funcionam; Enter pelo teclado confirma | | Pendente |


## Conclusão da sessão

- Critérios que esta sessão permite marcar: lobby local, reconexão local, encerramento pelo host, corrida local concluída com dois humanos, corrida com IA, itens multiplayer e retorno após fechamento abrupto do host. F07 e F08 permanecem parciais porque os critérios completos de três voltas, largada, HUD, minimapa, ultrapassagens e classificação nos painéis finais não foram documentados.
- Pendências e próximos passos: validar a comunicação real entre dois computadores, firewall da LAN, os critérios completos de F07 e F08, as três variantes de F11 com suas repetições, F09 completo, F10, F12, F15 e a sessão prolongada por pelo menos 10 minutos.
- Limitações novas ou confirmadas: não há segundo computador; loopback não substitui validação física; F11 está parcialmente validado sem medição exata e com variantes pendentes; F14 está parcialmente validado por falha de confirmação no PS4; F16 está parcialmente validado por duração inferior a 10 minutos; F12 não foi executado; a tela de resultados oferece somente ENCERRAR SALA e a revanche está fora do MVP como limitação separada.
