# Issue #52 — validação manual e comparação de perfis LAN

## Validação manual final do perfil A

O mantenedor aprovou a implementação da issue #52 e concluiu a validação manual final do perfil A. Estes foram os resultados que confirmou explicitamente.

| Comportamento | Resultado informado |
| --- | --- |
| Host | Normal, igual ao single-player |
| Cliente | Melhorou um pouco |
| Movimento remoto | Fluido |
| Observações adicionais | Nenhuma |

O relato final cobre os comportamentos da tabela. Áudio, colisões, câmeras, desconexões, reutilização e os demais passos do roteiro ficam sem confirmação individual para o perfil A. As observações específicas do perfil anterior constam abaixo.

## Validação manual do perfil anterior

O mantenedor informou que executou os 16 testes do roteiro com duas instâncias na mesma máquina e aprovou a implementação funcional. A tabela reúne os resultados que ele confirmou explicitamente.

| Comportamento | Resultado informado |
| --- | --- |
| Host | Dirigibilidade igual à do single-player |
| Cliente | Pequeno atraso, considerado jogável |
| Movimento remoto | Pequenas travadas |
| Áudio | Normal |
| Colisões | Sensação de movimentos travados, aparentemente semelhante à do jogo original |
| Câmeras, desconexões, reutilização e single-player | Funcionando |

O registro confirma a execução dos 16 testes e a aprovação geral. O relato deixou sem confirmação individual as verificações específicas de seleção de pista e karts, grade, barreira, cada comando e cada tipo de colisão ou desconexão. Os resultados automatizados dessas verificações estão nas seções de regressão.

A validação entre computadores físicos continua pendente na [issue #55](https://github.com/Blue-Raccoon-Interactive/Pixel-Bros-Racing/issues/55).

## Perfis

| Perfil | Inputs | Snapshots | Buffer local | Buffer remoto | Limite por remetente | Rajada |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Anterior | 30 Hz | 20 Hz | 50 ms | 100 ms | 45/s | 6 |
| A | 60 Hz | 30 Hz | 33 ms | 100 ms | 90/s | 12 |
| B | 60 Hz | 60 Hz | 16 ms | 50 ms | 90/s | 12 |

O limite sustentado foi de 1,5 vez a taxa de envio. A rajada equivaleu a 200 ms de comandos na taxa nominal de cada perfil. A expiração foi de 250 ms em todos. As configurações do comparativo foram aplicadas pelo executor de testes. O perfil anterior é identificado como `atual` no comando histórico de reprodução.

O perfil A é o padrão da corrida LAN e foi aprovado na validação manual final. Os sete parâmetros listados na tabela e no parágrafo anterior continuam configuráveis no script da corrida LAN.

## Método

- Godot 4.7.2 no Windows 10, Ryzen 7 5700X3D, 16 processadores lógicos, uma máquina. O benchmark gráfico usou duas janelas de 960×540 em modo de compatibilidade OpenGL. Todas as instâncias foram limitadas a 60 FPS.
- A latência começa na injeção do comando de aceleração e termina quando o kart ou o centro da câmera se desloca 0,1 pixel no espaço da pista. A coleta gráfica ocorre após a renderização. A coleta headless ocorre na atualização da cena. Cada caso de latência usa 36 amostras por jogador e perfil, com o kart parado antes de cada tentativa. O teste mede a resposta do jogo e da câmera, sem incluir o teclado e a apresentação física do monitor.
- Cada cenário registra seis janelas de cerca de 1,8 s com todos acelerando em uma reta, em faixas separadas. A CPU é a soma de tempo de usuário e de sistema dos processos Godot por janela. 100% representa um núcleo lógico ocupado durante a janela. O tráfego soma os payloads UDP, incluindo ENet. A medição no proxy inclui os datagramas posteriormente descartados e exclui os cabeçalhos UDP, IP e de enlace.
- O proxy local encaminha direto em loopback. Em rede degradada, usa a mesma semente por direção e cliente, atraso aleatório de 45–75 ms por sentido e 12% de probabilidade de perda. A variação de atraso também pode reordenar pacotes. Um apagão bidirecional de 450 ms testa a neutralização e a retomada separadamente das janelas de medição.
- O buffer está esgotado quando a linha de apresentação alcança a amostra mais nova. Uma travada é uma sequência de quadros com avanço menor que 0,01 pixel enquanto a velocidade apresentada é de pelo menos 50 px/s. O erro de velocidade compara o deslocamento visto entre quadros com a velocidade interpolada no mesmo intervalo. As amostras vêm do kart local e de um kart remoto observado no primeiro cliente.
- Os testes de câmera e de buffer zero isolam um fator por vez sobre o perfil anterior. A suavização da câmera foi ligada apenas no cliente de teste, com a velocidade `12` dos karts originais.

## Latência do comando ao movimento do kart

Cada célula contém mínimo, mediana, p95 e máximo, em ms. Foram 36 comandos por jogador em cada linha.

| Duas instâncias | Perfil | Host (ms) | Cliente (ms) |
| --- | --- | ---: | ---: |
| Gráficas em loopback | Anterior | 66,2 / 70,1 / 75,2 / 78,0 | 156,5 / 179,9 / 198,3 / 202,2 |
| Gráficas em loopback | A | 65,5 / 68,8 / 73,8 / 76,6 | 130,0 / 162,9 / 195,1 / 198,3 |
| Gráficas em loopback | B | 66,1 / 68,7 / 77,9 / 79,5 | 160,4 / 163,0 / 193,8 / 193,9 |
| Headless em loopback | Anterior | 31,2 / 31,5 / 31,8 / 31,9 | 114,8 / 131,6 / 148,2 / 148,2 |
| Headless em loopback | A | 14,5 / 31,5 / 32,3 / 34,3 | 97,7 / 98,3 / 114,9 / 119,9 |
| Headless em loopback | B | 31,3 / 31,6 / 31,8 / 32,1 | 97,9 / 98,2 / 98,3 / 98,3 |
| Headless com rede degradada | Anterior | 31,3 / 31,5 / 31,9 / 32,0 | 214,8 / 264,9 / 314,8 / 364,8 |
| Headless com rede degradada | A | 31,1 / 31,5 / 31,9 / 32,0 | 181,6 / 231,5 / 264,6 / 265,0 |
| Headless com rede degradada | B | 31,0 / 31,6 / 31,9 / 32,0 | 181,4 / 231,2 / 235,8 / 248,2 |

As medianas do host variaram até 1,4 ms entre perfis no teste gráfico e 0,1 ms no headless. No cliente, A ganhou 17,0 ms no gráfico, 33,3 ms no headless local e 33,4 ms em rede degradada sobre o perfil anterior. A e B ficaram separados por até 0,3 ms nas medianas. B teve vantagem no p95 headless, de 16,6 ms no loopback e 28,8 ms sob rede degradada.

## Interpolação e câmera

| Diagnóstico gráfico no cliente | Comando → kart (ms) | Comando → câmera (ms) | Câmera após o kart (ms) | Buffer local esgotado | Quadros locais sem avanço |
| --- | ---: | ---: | ---: | ---: | ---: |
| Anterior | 156,5 / 179,9 / 198,3 / 202,2 | 156,5 / 179,9 / 198,3 / 202,2 | 0,0 / 0,0 / 0,0 / 0,0 | 0,93% | 0,00% |
| Suavização ligada | 157,7 / 185,2 / 199,9 / 206,6 | 160,7 / 194,7 / 227,2 / 233,0 | 0,0 / 32,4 / 38,2 / 44,0 | 0,91% | 0,00% |
| Buffer local de 0 ms | 127,5 / 162,0 / 193,9 / 196,1 | 127,5 / 162,0 / 193,9 / 196,1 | 0,0 / 0,0 / 0,0 / 0,0 | 100,00% | 36,72% |

Cada célula de latência contém mínimo, mediana, p95 e máximo. A diferença câmera–kart é calculada por tentativa antes de agregar. No cliente original, a câmera acompanha o primeiro movimento no mesmo quadro. Ao reativar a suavização, ela acrescentou 32,4 ms de mediana. A câmera do host mantém a suavização original e levou cerca de 36 ms adicionais na medição gráfica. O atraso do kart cliente inclui as duas etapas de rede, a simulação no host e o buffer. Remover o buffer local reduziu a mediana em 17,9 ms. Com buffer zero, mais de um terço dos quadros do kart ficou sem avanço e houve travadas de até 64,1 ms em loopback.

A interpolação avança até o snapshot mais recente e aguarda outro quando o alcança. A estimação do relógio usa a menor diferença recente entre o horário de envio e de chegada, portanto variações de entrega consomem a margem do buffer. Quando a linha de apresentação atinge o último estado, o kart mantém a pose. O protocolo e a autoridade do host foram preservados.

Nas execuções gráficas, a mediana do intervalo entre quadros do host foi de 32 ms, com a física próxima de 60 Hz. O perfil B entregou aproximadamente 61 snapshots/s. Em 49% dos pares observados, os timestamps do host estavam separados por menos de 5 ms. Essa concentração é compatível com mais de um passo da física por quadro e ajuda a explicar as medianas gráficas semelhantes de A e B.

## Fluidez e esgotamento dos buffers

As porcentagens usam apenas quadros com velocidade apresentada de pelo menos 50 px/s. O travessão indica que não houve episódio sem avanço. Esgotamento indica falta de amostra futura para interpolar e um quadro nessa condição ainda pode avançar até o último estado disponível.

| Instâncias | Perfil | Local esgotado / sem avanço | Remoto esgotado / sem avanço | Travada local p95 / máx. (ms) | Travada remota p95 / máx. (ms) | Erro remoto med. / p95 / máx. (px/s) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 2 gráficas | Anterior | 0,93% / 0,00% | 0,00% / 0,00% | — | — | 55,9 / 138,3 / 276,5 |
| 2 gráficas | A | 0,00% / 0,00% | 0,00% / 0,00% | — | — | 12,2 / 122,1 / 142,9 |
| 2 gráficas | B | 0,61% / 0,00% | 0,00% / 0,00% | — | — | 12,2 / 135,2 / 283,4 |
| 2 headless | Anterior | 0,00% / 0,00% | 0,00% / 0,00% | — | — | 0,3 / 7,2 / 7,4 |
| 2 headless | A | 0,00% / 0,00% | 0,00% / 0,00% | — | — | 0,1 / 4,8 / 5,0 |
| 2 headless | B | 0,00% / 0,00% | 0,00% / 0,00% | — | — | 0,5 / 2,6 / 3,8 |
| 2 degradadas | Anterior | 30,07% / 15,71% | 5,57% / 6,53% | 118,4 / 150,0 | 93,3 / 100,0 | 2,3 / 294,0 / 1756,4 |
| 2 degradadas | A | 30,19% / 10,46% | 0,32% / 3,86% | 50,0 / 83,3 | 16,7 / 33,4 | 0,1 / 226,7 / 295,2 |
| 2 degradadas | B | 48,51% / 8,09% | 1,40% / 3,28% | 34,2 / 50,0 | 16,7 / 16,7 | 0,4 / 266,0 / 294,4 |
| 6 headless | Anterior | 0,00% / 0,00% | 0,00% / 0,00% | — | — | 0,2 / 7,2 / 7,4 |
| 6 headless | A | 0,30% / 0,15% | 0,15% / 0,00% | 17,9 / 17,9 | — | 0,2 / 4,9 / 548,0 |
| 6 headless | B | 0,91% / 0,00% | 0,00% / 0,00% | — | — | 0,6 / 2,9 / 54,6 |
| 6 degradadas | Anterior | 23,39% / 8,41% | 1,37% / 1,22% | 50,0 / 83,4 | 28,4 / 33,4 | 0,3 / 200,8 / 590,2 |
| 6 degradadas | A | 32,22% / 11,40% | 0,61% / 1,22% | 60,0 / 83,2 | 28,3 / 33,3 | 0,2 / 221,7 / 584,9 |
| 6 degradadas | B | 45,51% / 8,22% | 0,91% / 2,58% | 33,3 / 33,3 | 16,7 / 16,7 | 0,6 / 291,8 / 294,8 |

## Cadência e variação dos snapshots

A distância e a diferença de velocidade são medidas entre snapshots aceitos consecutivos do kart remoto. O jitter é a diferença absoluta entre o intervalo de chegada e o intervalo entre os timestamps do host. O ensaio em reta manteve o ângulo constante.

| Instâncias | Perfil | Recebidos med. (Hz) | Chegada med. / p95 / máx. (ms) | Jitter p95 / máx. (ms) | Distância med. / p95 / máx. (px) | Dif. de velocidade p95 / máx. (px/s) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 2 gráficas | Anterior | 20,1 | 62,2 / 64,1 / 95,2 | 1,9 / 31,8 | 14,7 / 14,7 / 14,7 | 14,5 / 14,5 |
| 2 gráficas | A | 30,1 | 32,0 / 32,3 / 64,4 | 1,1 / 6,0 | 9,8 / 9,8 / 13,4 | 9,7 / 19,3 |
| 2 gráficas | B | 60,7 | 30,9 / 32,0 / 64,9 | 0,9 / 31,8 | 4,9 / 4,9 / 4,9 | 4,8 / 4,8 |
| 2 headless | Anterior | 20,0 | 50,0 / 50,0 / 50,1 | 0,1 / 0,1 | 14,7 / 14,7 / 14,7 | 14,5 / 14,5 |
| 2 headless | A | 30,0 | 33,3 / 33,4 / 33,4 | 0,0 / 0,1 | 9,8 / 9,8 / 9,8 | 9,7 / 9,7 |
| 2 headless | B | 60,0 | 16,7 / 16,7 / 16,8 | 0,0 / 0,2 | 4,9 / 4,9 / 4,9 | 4,8 / 4,8 |
| 2 degradadas | Anterior | 17,8 | 50,0 / 116,6 / 216,7 | 33,4 / 33,4 | 14,7 / 29,4 / 58,8 | 14,5 / 43,5 |
| 2 degradadas | A | 26,8 | 33,3 / 66,7 / 133,3 | 33,3 / 33,4 | 9,8 / 16,3 / 29,4 | 9,7 / 29,0 |
| 2 degradadas | B | 48,1 | 16,7 / 50,0 / 83,3 | 16,7 / 33,4 | 4,9 / 9,8 / 19,6 | 9,7 / 19,3 |
| 6 headless | Anterior | 20,0 | 50,0 / 50,0 / 50,1 | 0,1 / 0,1 | 14,7 / 14,7 / 14,7 | 14,5 / 14,5 |
| 6 headless | A | 30,3 | 33,3 / 33,4 / 104,9 | 0,1 / 13,7 | 9,8 / 9,8 / 9,8 | 9,7 / 9,7 |
| 6 headless | B | 60,0 | 16,7 / 16,7 / 33,3 | 0,1 / 4,1 | 4,9 / 4,9 / 9,8 | 4,8 / 9,7 |
| 6 degradadas | Anterior | 17,9 | 50,0 / 100,0 / 150,0 | 16,7 / 33,4 | 14,7 / 29,4 / 44,1 | 14,5 / 29,0 |
| 6 degradadas | A | 26,1 | 33,3 / 66,7 / 116,7 | 33,3 / 33,4 | 9,8 / 19,6 / 29,4 | 9,7 / 29,0 |
| 6 degradadas | B | 48,1 | 16,7 / 50,0 / 66,7 | 16,7 / 33,4 | 4,9 / 9,8 / 19,6 | 9,7 / 19,3 |

## CPU e tráfego

CPU em percentual de um núcleo lógico. O total de tráfego soma o envio de todos os clientes e os snapshots distribuídos pelo host, além do restante do tráfego ENet capturado no proxy.

| Instâncias | Perfil | CPU host med. / p95 / máx. (%) | CPU grupo med. / p95 / máx. (%) | Envio / recepção med. (kB/s) | Tráfego total med. / p95 / máx. (kB/s) |
| --- | --- | ---: | ---: | ---: | ---: |
| 2 gráficas | Anterior | 6,9 / 9,1 / 9,5 | 16,1 / 24,9 / 26,9 | 1,3 / 2,6 | 3,9 / 3,9 / 4,0 |
| 2 gráficas | A | 6,1 / 12,8 / 13,9 | 14,3 / 18,2 / 18,2 | 2,6 / 3,8 | 6,5 / 6,6 / 6,6 |
| 2 gráficas | B | 6,5 / 8,9 / 9,5 | 13,9 / 18,4 / 19,1 | 2,6 / 7,7 | 10,3 / 10,4 / 10,4 |
| 2 headless | Anterior | 5,2 / 12,4 / 13,9 | 8,2 / 18,4 / 20,0 | 1,3 / 2,6 | 3,9 / 3,9 / 3,9 |
| 2 headless | A | 6,1 / 17,8 / 21,7 | 12,2 / 24,1 / 27,8 | 2,6 / 3,8 | 6,5 / 6,5 / 6,5 |
| 2 headless | B | 5,6 / 20,6 / 23,4 | 8,7 / 21,9 / 25,2 | 2,6 / 7,7 | 10,3 / 10,3 / 10,3 |
| 2 degradadas | Anterior | 6,5 / 11,1 / 12,2 | 11,3 / 17,1 / 18,2 | 1,3 / 2,6 | 3,9 / 3,9 / 3,9 |
| 2 degradadas | A | 5,6 / 10,4 / 11,3 | 6,5 / 15,6 / 17,4 | 2,6 / 3,8 | 6,4 / 6,4 / 6,5 |
| 2 degradadas | B | 3,0 / 6,7 / 7,8 | 7,8 / 12,8 / 13,9 | 2,6 / 7,6 | 10,2 / 10,3 / 10,3 |
| 6 headless | Anterior | 6,5 / 36,5 / 39,9 | 36,9 / 50,6 / 51,2 | 6,6 / 30,5 | 37,1 / 37,1 / 37,1 |
| 6 headless | A | 2,2 / 6,1 / 6,1 | 21,3 / 29,5 / 30,4 | 13,0 / 45,6 | 58,6 / 58,7 / 58,7 |
| 6 headless | B | 3,0 / 23,6 / 29,5 | 25,6 / 49,5 / 56,4 | 13,1 / 91,1 | 104,1 / 104,5 / 104,6 |
| 6 degradadas | Anterior | 3,5 / 30,2 / 38,2 | 22,6 / 47,1 / 52,1 | 6,6 / 30,4 | 37,0 / 37,1 / 37,1 |
| 6 degradadas | A | 5,6 / 14,8 / 14,8 | 20,8 / 35,8 / 37,3 | 13,0 / 45,6 | 58,6 / 58,6 / 58,6 |
| 6 degradadas | B | 3,0 / 22,6 / 23,4 | 25,6 / 45,8 / 47,7 | 13,0 / 91,0 | 104,1 / 104,1 / 104,1 |

## Perda de pacotes e estabilidade

A perda é medida nas janelas de corrida. A neutralização começa a contar no início do apagão. A retomada começa a contar quando o encaminhamento é religado. A saída do host é medida até o último participante restante retornar ao menu.

| Instâncias | Perfil | Datagramas descartados / enviados | Neutralização (ms) | Retomada (ms) | Saída do host (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| 2 degradadas | Anterior | 74 / 583 (12,69%) | 415,4 | 207,9 | — |
| 2 degradadas | A | 109 / 1017 (10,72%) | 414,6 | 125,1 | — |
| 2 degradadas | B | 141 / 1338 (10,54%) | 414,6 | 208,4 | — |
| 6 degradadas | Anterior | 352 / 3004 (11,72%) | 414,0 | 207,8 | 296,7 |
| 6 degradadas | A | 587 / 5146 (11,41%) | 414,9 | 124,9 | 296,8 |
| 6 degradadas | B | 797 / 6750 (11,81%) | 414,9 | 208,3 | 380,3 |

As 15 combinações de perfil e cenário e os dois diagnósticos gráficos passaram na execução final. Os três perfis mantiveram o movimento independente e o recebimento de comandos com seis participantes nos dois cenários de rede. A saída de um participante removeu seu kart e preservou a corrida dos demais. Nos cenários locais, o host aceitou parte da rajada de 48 mensagens válidas e limitou o restante. Sob perda, os controles expiraram durante o apagão e voltaram após o restabelecimento sem reconexão. Os tempos incluem o trânsito de pacotes e a observação do estado pelo executor.

Com seis instâncias em loopback, a saída do host levou de 214 a 502 ms até o último cliente chegar ao menu. Uma execução preliminar com A sob perda excedeu a janela de observação de 12 s. O executor foi ajustado para aguardar até 65 s em todos os perfis, para abranger o timeout do transporte. Os tempos da tabela são da matriz final.

## Decisão sobre o perfil

A cena usa inputs a 60 Hz, snapshots a 30 Hz, buffers local de 33 ms e remoto de 100 ms, limite de 90 mensagens por segundo por remetente, rajada de 12 e expiração de 250 ms.

- Em duas janelas gráficas, A reduziu a mediana do cliente de 179,9 para 162,9 ms. O erro mediano de velocidade remota caiu de 55,9 para 12,2 px/s. Os três perfis completaram as janelas gráficas sem travadas pela definição do ensaio.
- Com seis instâncias sob perda, A e o perfil anterior tiveram 1,22% dos quadros remotos sem avanço. A reduziu o p95 do intervalo entre snapshots de 100,0 para 66,7 ms. O kart local ficou sem avanço em 11,40% dos quadros com A, ante 8,41% com o perfil anterior e 8,22% com B. O buffer local ficou esgotado em 32,22% com A e 45,51% com B.
- B oferece p95 de resposta menor em headless e passos menores entre snapshots. Com seis instâncias sob perda, teve mais quadros remotos sem avanço que A (2,58% contra 1,22%), em episódios mais curtos (máximo de 16,7 contra 33,3 ms). O tráfego mediano de A foi de 58,6 kB/s com seis, frente a 104,1 kB/s de B e cerca de 37 kB/s do perfil anterior. A usa cerca de 44% menos tráfego que B nessa carga.
- A física do host manteve mediana próxima de 60 Hz em todos os cenários. A CPU variou entre janelas e os testes curtos dão suporte à comparação de tráfego. A comparação de CPU permanece descritiva para esta máquina.

## Regressão anterior à adoção do perfil A

- **Headless.** Passaram os testes da corrida com duas a seis instâncias. Cobriram a barreira, controles, física, rejeição de snapshots obsoletos, desconexões e reutilização. Após encerramento abrupto do host, o cliente retornou em 7,2 s.
- **Gráfico automatizado.** Passou o teste da corrida com duas janelas, movimento, colisões, câmera e apresentação.
- **Rede simulada.** Passou o teste de corrida com 960 datagramas entregues e 133 descartados. A sonda original registrou mediana de 31,4 ms e máximo isolado de 609,2 ms no host, com causa indeterminada. Essa sonda tem sete amostras e usa um protocolo de medição diferente do comparativo.
- **Lobby e single-player.** Passaram os sete cenários da suíte do lobby, incluindo admissão, prontidão, timeouts, reutilização, navegação e início do single-player.
- **Manual.** O mantenedor confirmou a execução dos 16 casos em duas instâncias e aprovou a implementação funcional do perfil anterior. Os resultados individuais disponíveis constam no início deste registro.

## Limites da comparação

As sessões do comparativo com seis instâncias foram headless e mediram janelas curtas de corrida. A amostragem de percentis de CPU e tráfego contém seis janelas por combinação e descreve apenas este equipamento. O ensaio de fluidez compara aceleração em reta e observa um kart remoto em um cliente.

## Verificação final do perfil A

### Sessão prolongada com seis instâncias headless

A corrida permaneceu ativa por **302,8 s**, com um host e cinco clientes em loopback. A cena carregou os valores padrão sem substituição pelo executor. O proxy aplicou 45–75 ms de atraso por sentido e 12% de probabilidade de descarte. Os seis karts se moveram nas 25 janelas em reta e o host continuou recebendo controles dos cinco clientes durante a mesma sessão.

Os cinco clientes mantiveram 30 buffers no total. Nas 750 leituras de ocupação, a mediana foi de quatro amostras e o maior valor de uma leitura foi cinco. A instrumentação de cada inserção registrou pico de seis em toda a sessão, frente ao teto de 32 por buffer. A mediana permaneceu em quatro no primeiro e no último ponto de verificação. Depois do encerramento, as seis instâncias registraram zero karts, zero réplicas e zero estados de controle remoto antes do retorno ao menu.

### Quadros locais sem avanço

A 30 Hz, o intervalo nominal entre snapshots é de 33,3 ms. O buffer local de 33 ms tem aproximadamente a duração de um intervalo. O atraso variável e a perda de datagramas podem alongar a espera pelo próximo estado. Quando o tempo de apresentação alcança o último snapshot, a réplica mantém a pose até receber outro. A velocidade exibida ainda pode estar acima de 50 px/s durante essa espera, o que explica o critério de quadros sem avanço usado em reta.

O teste conta os quadros que alcançaram a última amostra e, entre os quadros sem avanço, quantos mantiveram o mesmo tempo de apresentação nesse limite. O controle altera apenas o buffer local para 50 ms e usa a mesma política de atraso e perda. As sessões são independentes e a semente do proxy não garante entregas idênticas. A configuração final mantém a interpolação da corrida LAN e os buffers aprovados.

| Buffer local | Quadros elegíveis | Buffer esgotado | Sem avanço | Sem avanço e preso ao último snapshot | Duração da travada med. / p95 / máx. |
| --- | ---: | ---: | ---: | ---: | ---: |
| 33 ms (perfil A) | 2.628 | 819 (31,16%) | 294 (11,19%) | 294 | 16,7 / 50,0 / 100,0 ms |
| 50 ms (controle) | 2.634 | 231 (8,77%) | 158 (6,00%) | 90 | 16,7 / 45,0 / 100,0 ms |

Cada linha resume 24 janelas de aceleração com seis participantes. Nos dois casos, o intervalo entre snapshots aceitos teve mediana de 33,3 ms, p95 de 66,7 ms e máximo de 133,3 ms. Todos os 294 quadros sem avanço do perfil A repetiram o tempo de apresentação no último snapshot. A margem adicional de 17 ms reduziu a frequência de esgotamento no controle. O teste direcionado mediu fluidez em reta. A seção de latência registra o custo de buffers de apresentação observado no comparativo anterior.

### Retorno ao menu após saída do host

Ao pressionar **Esc**, o host fecha a sessão e o `ENetMultiplayerPeer`. O fechamento imediato chama `peer_disconnect_now`. O Godot documenta que a notificação ao cliente pode se perder. O cliente da corrida retorna ao menu depois que a desconexão é sinalizada, inclusive quando o ENet a detecta por timeout. [Implementação do fechamento no Godot](https://github.com/godotengine/godot/blob/master/modules/enet/enet_multiplayer_peer.cpp#L1663) · [Documentação de peer_disconnect_now](https://docs.godotengine.org/en/stable/classes/class_enetpacketpeer.html#class-enetpacketpeer-method-peer-disconnect-now)

No ensaio curto com seis participantes, o cliente cujo enlace teve datagramas suprimidos na saída levou 11,62 s para chegar ao menu. Os outros quatro chegaram em 301–305 ms. Em uma sessão curta de controle, com 12% de probabilidade de perda aleatória no proxy, um cliente levou 12,86 s. Nos dois casos a transição depois de a sessão sinalizar seu fim levou menos de 175 ms nesses clientes. O teste reproduziu a demora e a localizou na espera pelo transporte. A rodada preliminar do comparativo carece de uma captura que identifique o datagrama que deixou de chegar.

Ao fim da sessão prolongada, o proxy suprimiu dois datagramas do host para um cliente por uma janela de 450 ms em torno do encerramento. Esse cliente levou **12,18 s** até o menu, dos quais **228 ms** transcorreram após o sinal de fim de sessão. Os outros quatro chegaram ao menu em **262–307 ms**. A espera pelo ENet pode afetar saídas pelo **Esc** e encerramentos abruptos na presença de perdas.

### Regressões com o perfil A

| Execução | Resultado |
| --- | --- |
| Headless em loopback | Dois cenários passaram, incluindo a grade com seis karts, barreira, controles independentes, comandos inválidos, obsoletos e em rajada, remoção de jogadores, snapshots antigos e reutilização. A queda abrupta do host levou 6,9 s até o retorno do cliente. |
| Gráfico automatizado | Duas janelas passaram pelos testes de renderização, controles, colisões, câmera e apresentação. A escuta do áudio do perfil A ficou sem confirmação individual. |
| Rede simulada | Passaram os testes de início, direção, freio, colisões e convergência. O proxy entregou 1.520 datagramas e descartou 206. |
| Lobby e single-player | Passaram os sete cenários do lobby, incluindo admissão, prontidão, timeouts da barreira, reuso, navegação, seleção e início da corrida single-player com câmera e movimento do kart. |

A sonda de regressão fez sete medições do comando até o primeiro movimento por jogador em cada cenário. Os valores são mediana e faixa observada, em ms.

| Execução | Host | Cliente |
| --- | ---: | ---: |
| Headless em loopback | 31,2 · 30,9–31,4 | 97,7 · 97,3–98,1 |
| Gráfica em loopback | 71,0 · 68,1–76,4 | 162,0 · 159,5–168,2 |
| Headless com rede simulada | 31,2 · 31,0–31,4 | 214,5 · 197,6–247,9 |

Na revisão técnica após a aprovação manual, passaram novamente os quatro cenários da corrida LAN e os sete da suíte de lobby, incluindo o single-player. O cenário com perda simulada entregou 1.490 datagramas e descartou 203. Em loopback, a queda abrupta do host levou 6,7 s até o retorno ao menu.

## Assimetria de colisão para issue independente

Em `_resolve_kart_collision` de `kart.gd`, o kart que detecta contato encerra o tratamento do impulso quando seu `get_instance_id()` é maior que o do outro kart. Nos testes da #52, quando o kart de ID maior atingiu o menor parado, houve contato sólido e o atingido registrou `0 px/s` de impulso adicional. Ao inverter os papéis, o atingido se deslocou. O relato manual de movimentos travados durante colisões é compatível com o comportamento original. Uma investigação futura pode reproduzir os dois sentidos com o segundo kart parado e comparar o deslocamento e o impulso na mesma situação no single-player e no host LAN.

A regressão com o perfil A repetiu os `0 px/s` de impulso adicional no primeiro contato do kart de ID maior nas três modalidades de teste da dupla.

## Reprodução

O executor usa Python 3 com `psutil`, Godot e os recursos do projeto já importados. Execute na raiz do worktree, com o executável nativo do Godot.

```powershell
python -B -X utf8 tests/multiplayer/run_lan_profile_benchmark.py --godot 'C:/caminho/para/Godot.exe' --output .godot/lan-profile-results --profile atual A B camera buffer-zero --case grafico headless degradado seis seis-degradado --samples 36 --segments 6
python -B -X utf8 tests/multiplayer/summarize_lan_profile_benchmark.py .godot/lan-profile-results
```

Execute a verificação final do perfil A e as regressões na raiz deste worktree.

```powershell
$godotLan52 = 'C:/caminho/para/Godot.exe'
python -B -X utf8 tests/multiplayer/run_lan_profile_stability.py --godot $godotLan52 --output .godot/lan-profile-stability
python -B -X utf8 tests/multiplayer/run_lan_race_tests.py --godot $godotLan52 --suite all
python -B -X utf8 tests/multiplayer/run_lobby_tests.py --godot $godotLan52
```

## Roteiro de reprodução manual do perfil A

1. No Godot, habilite duas instâncias em **Debug → Customize Run Instances…** e rode com **F5**. Crie a sala na porta `7000` e conecte o cliente usando `127.0.0.1`. Selecione dois karts diferentes, marque ambos como prontos e inicie a corrida pelo host.
2. Confirme a pista, os karts e a grade. Alterne o foco entre as janelas. Em cada uma, acelere, freie e vire, observando a resposta do kart local, a câmera, o motor e a fluidez do outro kart. Teste contato com o outro kart e com uma parede.
3. Saia pelo **Esc** no cliente e confira a remoção do kart no host. Saia no host, recrie a sala e inicie outra corrida. Nela, saia pelo **Esc** primeiro no host e verifique o retorno do cliente ao menu. Em outra sessão, repita fechando apenas o processo do host e registre o tempo até o menu se perceber demora.
4. Inicie o single-player e confirme direção, câmera e navegação. Registre separadamente os resultados observados no host e no cliente, incluindo quaisquer passos que ainda não tenham confirmação individual.
