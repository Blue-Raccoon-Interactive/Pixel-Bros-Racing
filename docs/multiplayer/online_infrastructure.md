# Pixel Bros Racing · Issue #56 · Infraestrutura Online

## Arquitetura

Uma VPS Linux x86-64 com IPv4 público pode hospedar os quatro serviços do MVP. Caddy termina TLS e encaminha `/tube` para o tracker WebSocket, `/healthz` para o health do tracker e `/turn/credentials` para o emissor. Tracker e emissor só participam da rede privada do Compose. Coturn usa a rede do host Linux para manter os endereços e portas de relay anunciados pelo ICE. Os canais de partida WebRTC seguem diretamente entre os jogadores quando possível.

O host mantém autoridade sobre lobby, sincronização, IA, itens e corrida. Online continua usando convite de cinco caracteres com distinção entre maiúsculas e minúsculas, senha conferida pelo host pelo canal WebRTC e até seis pilotos. O tracker mantém salas em memória e exige que sejam recriadas após um reinício. A Rede Local continua em ENet/UDP com protocolo v9. [Integração Tube da etapa 2](online_tube_integration.md).

O cliente pede credenciais por HTTPS a cada tentativa de criar ou entrar em uma sala quando o pacote tem TURN configurado. O emissor retorna usuário com expiração e senha temporária compatíveis com o mecanismo REST do Coturn. O segredo compartilhado fica no servidor. Um pacote preparado com TURN apresenta uma mensagem e encerra a tentativa quando o emissor falha. O pacote com WSS/STUN permite ensaiar o caminho direto sem depender da API. As credenciais duram até uma hora, e a renovação ocorre na próxima tentativa. Uma sala que ficou ociosa além desse período pode precisar ser recriada para admitir novos jogadores.

A API é pública para o cliente nativo do MVP. Aceita apenas POST vazio, rejeita chamadas com `Origin`, envia `Cache-Control: no-store` e limita a emissão a 12 por IP e 120 no total por janela de 60 s. Caddy substitui o IP recebido pelo IP da conexão TCP. O limite por IP é compartilhado atrás de NAT. Use o DNS diretamente para a VPS, sem CDN ou proxy intermediário. A senha do lobby permanece independente. Coturn limita usuários, alocações, banda e destinos. Habilite NTP nos servidores e mantenha os clientes com horário automático. [Proxy reverso Caddy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy), [Configuração Coturn](https://github.com/coturn/coturn/blob/4.7.0/examples/etc/turnserver.conf).

## VPS e firewall

Use uma VPS Linux x86-64 com Docker Engine e Compose v2, 1 vCPU, 1 GiB de RAM, 25 GiB de SSD e IPv4 público. A estimativa inicial pressupõe até quatro ou cinco salas completas simultâneas. O tracker tem 36 conexões, incluindo handshakes e lobby, e Coturn tem até 80 alocações com 100 portas UDP de relay. Confirme concorrência, consumo e saturação em teste de carga antes de expandir. A arquitetura tem uma VM, um tracker e um emissor.

| Entrada | Origem | Função |
| --- | --- | --- |
| TCP 22 | IP ou CIDR de administração | SSH |
| TCP 80 | Internet | Redirecionamento HTTPS e validação ACME |
| TCP 443 | Internet | HTTPS, emissão e WSS |
| UDP 3478 | Internet | STUN e transporte preferencial para TURN |
| TCP 3478 | Internet | Transporte TURN TCP opcional quando cliente e rede suportarem |
| UDP 49160–49259 | Internet | Portas de relay ICE/Coturn |

Mantenha TCP 17702, 17703, 8080 e 8081 fora do firewall público. O Compose publica somente 80/443. TCP 5349 e UDP 443 ficam fechadas nesta configuração. Se houver política de saída restritiva, permita DNS, NTP, HTTPS para ACME e UDP para as portas ICE dos peers públicos, além do tráfego de retorno. Configure o firewall do provedor porque o Docker pode publicar portas contornando regras locais de UFW. [Docker e UFW](https://docs.docker.com/engine/network/packet-filtering-firewalls/#docker-and-ufw).

## Implantação futura em uma única VPS

1. Disponibilize uma VPS Ubuntu 24.04 LTS x86-64 com Docker Engine e Compose instalados pelo guia oficial. Na VPS, rode `docker version`, `docker compose version` e `timedatectl status`. Aplique no firewall do provedor exatamente as entradas da tabela e confirme o SSH antes de fechar a sessão administrativa. [Instalação do Docker no Ubuntu](https://docs.docker.com/engine/install/ubuntu/).
2. Crie dois registros DNS tipo A, por exemplo `online.example.com` e `turn.example.com`, ambos apontando para o IPv4 público da VPS. Substitua os valores de exemplo pelos domínios autorizados. Confira de outra rede com `dig +short A online.example.com` e `dig +short A turn.example.com`. Use apenas IPv4 nesta configuração. Reserve 80 e 443 para o Caddy.
3. Transfira o checkout revisado para a VPS por um canal autorizado. Na raiz dele, execute a preparação abaixo. O domínio da sinalização deve estar publicado antes de subir o Caddy.

```sh
set -eu
sudo apt-get update
sudo apt-get install -y --no-install-recommends ca-certificates curl openssl unzip
cd tools/online_tube

zip=Godot_v4.7.2-stable_linux.x86_64.zip
release=https://github.com/godotengine/godot-builds/releases/download/4.7.2-stable
download="$(mktemp -d)"
curl --fail --location --output "$download/$zip" "$release/$zip"
(
  cd "$download"
  printf '%s  %s\n' cadd3204e728a35d3f13adb7fd0d7902636b79f6b95c40c265eb73b6c35329e4 "$zip" | sha256sum --check --strict
)
unzip -p "$download/$zip" Godot_v4.7.2-stable_linux.x86_64 > tracker/godot-linux-x86_64
godot_hash="$(sha256sum tracker/godot-linux-x86_64 | cut -d ' ' -f 1)"
test "$godot_hash" = 8d106cbe6144c2dc7e881d61d2429c1a8a76e6b22ef48bd5e48dcf934953f71e

test ! -e .env
test ! -e secrets/turn_secret
install -d -m 700 secrets
(umask 077; openssl rand -hex 32 > secrets/turn_secret)
chmod 0444 secrets/turn_secret
install -m 600 .env.example .env
sed -i "s/^PBR_GODOT_SHA256=.*/PBR_GODOT_SHA256=$godot_hash/" .env
```

Os hashes correspondem à publicação oficial e o Dockerfile verifica o binário extraído e a versão `4.7.2.stable.official.ed1daf0bf`. O diretório `secrets/` é privado no host. O arquivo deve ser legível pelos dois processos não root no Docker Compose via montagem; ambos o recebem em `/run/secrets/turn_secret`. Guarde o segredo em armazenamento administrativo protegido. [Release Godot 4.7.2](https://github.com/godotengine/godot-builds/releases/tag/4.7.2-stable), [Secrets do Compose](https://docs.docker.com/compose/how-tos/use-secrets/).

4. Edite `.env` mantendo o hash do passo anterior. Se o IPv4 público estiver diretamente configurado na interface da VPS, use esse IPv4 em `PBR_TURN_BIND_IP` e deixe `PBR_TURN_PUBLIC_IP` em branco. Consulte `ip -4 addr show scope global`. Se a VPS estiver atrás de NAT estático 1:1, use o IPv4 local em `PBR_TURN_BIND_IP`, o IPv4 público em `PBR_TURN_PUBLIC_IP` e preserve no NAT as portas 3478 e toda a faixa de relay indicada. Valores de exemplo abaixo.

```dotenv
PBR_TRACKER_DOMAIN=online.example.com
PBR_WEB_BIND_IP=0.0.0.0
PBR_TURN_REALM=turn.example.com
PBR_TURN_BIND_IP=203.0.113.10
PBR_TURN_PUBLIC_IP=
PBR_TURN_TTL_SECONDS=3600
```

5. Na pasta `tools/online_tube`, valide e suba os serviços. Use uma conta autorizada a operar o Docker.

```sh
docker compose config --quiet
docker compose build --pull tracker coturn
docker compose up -d --wait --wait-timeout 120
docker compose ps
docker compose logs --tail 100 tracker caddy turn-api coturn
curl --fail --show-error https://online.example.com/healthz
```

Use os logs do Caddy para confirmar obtenção de certificado e valide o HTTPS a partir de outra rede. As portas 80/443, a resolução DNS e os volumes persistentes `caddy_data` e `caddy_config` permitem a emissão e renovação automáticas. Preserve esses volumes em atualizações. Para parada programada, `docker compose down` encerra os serviços e preserva os volumes. Avise os jogadores antes, porque as salas ficam em memória.

## Validação do ambiente e entre duas redes

- **Laboratório Linux.** Use os valores de loopback de `.env.example` com hash e segredo preparados acima. O Caddy emite certificado de CA local para `localhost`. Extraia a raiz com `docker compose cp caddy:/data/caddy/pki/authorities/local/root.crt ./pbr-local-ca.crt`. Consulte `curl --cacert pbr-local-ca.crt https://localhost/healthz` e use essa CA em um projeto de desenvolvimento descartável para o Godot. O Coturn rejeita destinos de loopback e privados. Use o teste em redes distintas para validar retransmissão. Docker Desktop em Windows requer suporte específico de host networking; o alvo do roteiro é Docker Engine em Linux.
- **Saúde e rejeições.** Confira os quatro estados `healthy` no `docker compose ps`. Verifique HTTP 200 em `/healthz`, HTTP 404 em `/tube` sem Upgrade e nas rotas ausentes, HTTP 405 em `GET /turn/credentials` e HTTP 400 em POST com corpo ou `Origin`. Um POST vazio em `https://online.example.com/turn/credentials` deve retornar HTTP 200, `Cache-Control: no-store`, `username`, `credential` e `expires_at`. Na mesma janela de 60 s, o décimo terceiro POST válido de um IP retorna 429 com `Retry-After`, mesmo se o solicitante enviar outro `X-PBR-Client-IP`. Faça esse ensaio em janela controlada. Evite gravar as credenciais nas evidências.
- **Emissão e expiração no Coturn.** Em laboratório com endereços roteáveis ou na primeira janela autorizada da VPS, use temporariamente `PBR_TURN_TTL_SECONDS=30` e recrie `turn-api` com `docker compose up -d --force-recreate turn-api`. Em uma máquina Linux externa com `coturn`, `curl` e `jq`, execute os comandos abaixo e confira no log Coturn que o mesmo usuário foi capaz de alocar antes do horário e teve nova alocação rejeitada depois dele. Restaure o TTL de 3600 e recrie a API antes da validação humana. [Ferramentas Coturn](https://github.com/coturn/coturn/wiki/turnutils_uclient).

```sh
response="$(curl --fail --silent --show-error --request POST https://online.example.com/turn/credentials)"
username="$(printf '%s' "$response" | jq -er .username)"
credential="$(printf '%s' "$response" | jq -er .credential)"
expiry="$(printf '%s' "$response" | jq -er .expires_at)"
unset response
timeout 15s turnutils_uclient -v -y -n 5 -p 3478 -u "$username" -w "$credential" turn.example.com
while [ "$(date +%s)" -le "$expiry" ]; do sleep 1; done
timeout 15s turnutils_uclient -v -y -n 5 -p 3478 -u "$username" -w "$credential" turn.example.com
unset username credential expiry
```

1. Em dois PCs Windows de redes distintas, como banda larga e 4G/5G sem VPN, extraia o pacote direto com WSS/STUN. Abra o jogo, crie uma sala, compartilhe convite e senha por canal privado, entre, confirme a prontidão, corra três voltas e confira HUD e classificação em ambos. Anote horário, redes, pacote, RTT, resultado e logs sem credenciais.
2. Verifique convite inexistente, senha incorreta, desistência durante a conexão, saída do cliente, encerramento pelo host e abertura de uma nova sala. Confirme que os clientes retornam ao menu após o encerramento e que o convite anterior deixa de aceitar jogadores.
3. Repita com o pacote TURN. Para comprovar retransmissão, em redes de teste controladas bloqueie o tráfego direto entre todas as interfaces/candidatos dos dois clientes, incluindo IPv6, preservando DNS, HTTPS/WSS, UDP 3478 e a faixa UDP de relay com destino à VPS. Use o pacote direto como controle negativo sob o mesmo bloqueio e inicie processos novos para o ensaio TURN. Confirme no Coturn as alocações e tráfego de ida e volta durante a corrida. O WebRTC Native 1.2.2 integrado não expõe o par ICE selecionado pelo jogo; só ver candidatos, RTT ou uma sessão em loopback é evidência insuficiente. Se não houver política de rede controlável, registre o cenário forçado como pendente.
4. Faça uma rodada LAN e uma single-player com o mesmo pacote, sem depender da infraestrutura. A aprovação final pertence aos revisores humanos.

## Exportação Windows x64

Use o Godot **4.7.2.stable.official.ed1daf0bf**, com templates da mesma versão. O instalador fixa Tube em `2dfc5c1ef8432af121eee775b5cd4ca2edc93bca` e WebRTC Native em `1.2.2-stable`. O empacotador grava as URLs na cópia de exportação e inclui EXE, PCK, DLL e licenças. Os jogadores extraem todos os arquivos e abrem `Pixel Bros Racing.exe`.

```powershell
$Godot = 'C:\Godot\Godot_v4.7.2-stable_win64_console.exe'
python tools/install_online_dependencies.py
$SignalHost = 'online.example.com'
$TurnHost = 'turn.example.com'
$Tracker = "wss://${SignalHost}/tube"
$Stun = "stun:${TurnHost}:3478"
$Turn = "turn:${TurnHost}:3478"
$Issuer = "https://${SignalHost}/turn/credentials"
python tools/package_online_windows.py --godot $Godot --tracker $Tracker --stun $Stun --turn $Turn --turn-credentials-url $Issuer --output .godot/PBR-Windows-x64.zip
python tools/package_online_windows.py --godot $Godot --tracker $Tracker --stun $Stun --output .godot/PBR-Windows-x64-direto.zip
```

Troque os domínios de exemplo pelos aprovados após verificar certificados e DNS. Sem `--tracker`, o Online exibe o aviso de indisponibilidade. Use `--development` para identificar um pacote de laboratório ou permitir tracker privado `ws://`. Em release, o emissor requer HTTPS e o tracker requer WSS.

## Estimativa de capacidade e custo

O benchmark da etapa 1, preservado em `docs/multiplayer/online_poc.md` no checkout da prova de conceito, mediu seis jogadores por 300 s. Tube registrou 8,396 MB recebidos e 14,403 MB enviados pelo host em dados da aplicação. O ENet registrou 9,004 MB de entrada e 14,728 MB de saída em payload UDP. Use a soma do ENet como aproximação inicial de **23,732 MB de saída de um relay** em uma partida com todo o tráfego retransmitido, ou **0,63 Mbit/s** médios. Com 30% de folga, planeje **31 MB por partida de cinco minutos** e **0,82 Mbit/s** médios por sentido no relay. Tráfego real de TURN e WebRTC, pares com duas alocações, picos, retransmissões e sinalização exigem medição própria.

Cinco salas nesse perfil ficam em torno de 4,1 Mbit/s médios por sentido. Para o piloto, reserve pelo menos 10 Mbit/s utilizáveis e acompanhe picos. Mil partidas inteiramente retransmitidas representam cerca de 31 GB decimais de saída no modelo, além de sinalização, atualizações e demais tráfego. Se apenas uma fração usar relay, multiplique a parcela estimada por essa fração. A memória medida no benchmark Tube foi cerca de 107 MiB por processo do jogo na máquina de teste; isso não é medição dos quatro serviços na VPS.

Como referência de preço consultada em janeiro de 2027, DigitalOcean Basic com 1 vCPU, 1 GiB, 25 GiB e 1.000 GiB de saída custa **US$ 6/mês**. O excedente é **US$ 0,01/GiB**. A estimativa exclui domínio, impostos e opcionais. [Preço Droplets](https://www.digitalocean.com/pricing/droplets), [Franquia de tráfego](https://docs.digitalocean.com/platform/billing/bandwidth/).

## Reproduzir regressões

```powershell
python tests/multiplayer/run_lobby_tests.py --godot $Godot --transport lan
python tests/multiplayer/run_lobby_tests.py --godot $Godot --transport online
python tests/multiplayer/run_full_lan_race_tests.py --godot $Godot --transport lan
python tests/multiplayer/run_full_lan_race_tests.py --godot $Godot --transport online
python tests/multiplayer/run_lan_menu_tests.py --godot $Godot --transport lan
python tests/multiplayer/run_lan_menu_tests.py --godot $Godot --transport online
python tests/multiplayer/run_lan_race_tests.py --godot $Godot --transport lan
python tests/multiplayer/run_lan_race_tests.py --godot $Godot --transport online
python tests/multiplayer/run_lan_items_tests.py --godot $Godot --transport lan --suite integracao
python tests/multiplayer/run_lan_items_tests.py --godot $Godot --transport online --suite integracao
python tests/multiplayer/run_lan_items_tests.py --godot $Godot --transport lan --suite audio
python tests/multiplayer/run_online_ui_tests.py --godot $Godot --captures .godot/capturas-online
# Em cópia de teste sem addons Online.
python tests/multiplayer/run_lobby_tests.py --godot $Godot --transport online --without-online-addons
```

A etapa 3.1 reproduziu o volume de coleta de 6,857 dB em `develop` limpa. O histórico em `b58abec` (PR #80) mostra que a alteração de 6,976 para 6,857 dB foi intencional. A etapa 4A atualiza somente a expectativa, mantendo tolerância e demais asserções. Também atualiza a expectativa da mensagem para instalações sem complementos Online, preservando as verificações funcionais.

### Evidências da etapa 3

A etapa 3 registrou a abertura em janela real do EXE sem endpoint, verificou o PE x64, a DLL e a presença de Tube/WebRTC no PCK, e capturou seis telas em `Etapa-3-capturas.zip`. O pacote `Pixel-Bros-Racing-Etapa-3-Windows-x64.zip` tem SHA-256 `df0d69e752ac9e7298aed69c25b2932a660a970a6e68494c2b7ffed2ac2624ad`. Na etapa 3 os testes do tracker cobriram HTTP 200/404, teto de 36 conexões, expiração do handshake e parada por sinalizador. A divergência nos testes dos itens era a expectativa de volume descrita acima.

## Resultados da etapa 4A

### Primeira execução e resultados

| Escopo | Resultado observado |
| --- | --- |
| Base e recuperação | O histórico de `develop` confirma as PRs #94–#98 em `fb9839f`. `origin/develop` retornou `fb9839f7bc7dfaf4c85fecf6e6eb94b453abc866` antes e depois das alterações. O ZIP da etapa 3.1 mantém o SHA-256 `58d74fa5442e0bfa129b088a517cad4c1f84df631f14a81ce8bd07c43def431e`. A cópia gravável de `feat/56-online-tube` foi conferida com os 131 arquivos do ponto de recuperação antes da implementação. |
| Regressões antes da infraestrutura | Integração dos itens em LAN e Online e teste de indisponibilidade sem complementos Online passaram após corrigir as expectativas. |
| Regressões após a infraestrutura | Lobby, corrida completa, menus e sincronização passaram em LAN e Online. A corrida completa em LAN incluiu três voltas, resultados e repetição single-player. O teste da interface Online passou e gerou seis capturas. |
| Itens single-player | A suíte de áudio e itens passou. Exercitou SFX, coleta, HUD, respawn, uso dos quatro itens e uso pela IA. |
| Itens Online | A primeira execução após a integração teve seis aprovações de sete. O cenário `test_lan_ai` atingiu o tempo limite ao aguardar no cliente a criação de óleo lançado pelo host. O reteste integral passou nos sete cenários em 181,492 s. As duas execuções estão registradas, sem ajuste de tempo, física ou balanceamento. |
| Tracker e TLS local | Binário Linux oficial conferido por SHA-256. Caddy validou o Caddyfile. Caddy, tracker Godot e API iniciaram como processos locais no Windows. Os três endpoints de saúde responderam. O tracker aceitou anúncio por WSS, rejeitou upgrade inválido e frame binário, limpou a sessão e reabriu sala. Encerrou com código 0 pelo sinalizador. |
| WebRTC e credenciais | Dois processos Godot trocaram dados diretamente por WebRTC com sinalização WSS e CA local confiável. Em teste separado, o Godot obteve credenciais por HTTPS antes de abrir sala com TURN configurado. Falha da API foi apresentada na interface e limpou a tentativa. |
| Proteções do emissor | Conferidos HMAC, usuários distintos, cabeçalho `no-store`, respostas 400, 404, 405 e 429, limite de 12 por IP e 120 no total, neutralização de IP de origem forjado e passagem do prazo de expiração anunciado. |
| Docker e relay | `docker compose config --quiet` retornou 0. A tentativa de iniciar Docker Desktop esbarrou em acesso negado no WSL. Build e `up --wait` retornaram 1 porque o daemon e o pipe `//./pipe/docker_engine` estavam indisponíveis. Naquele momento, os ensaios em containers e no Coturn ficaram pendentes. A execução com Docker Desktop está registrada abaixo. TLS com CA pública e o ensaio entre duas redes ficam para a implantação e a revisão humana. |
| Exportação Windows | `PBR-Etapa4A-Windows-x64-exemplo.zip` contém EXE PE x64, PCK, DLL, licenças e quatro endpoints de exemplo no PCK. SHA-256 `9bca1da7ba626be07c4380240e4e30716854dd2a204ec81bcd7c4a41463e3828`. O EXE iniciou e encerrou com código 0 em modo headless a partir da pasta extraída. O ambiente Windows emitiu aviso de leitura das raízes de certificados. O teste WSS utilizou a CA local explicitamente confiada. O exportador rejeitou TURN sem emissor e emissor HTTP no release. |

O repositório de trabalho é a cópia local de `feat/56-online-tube` na pasta da sessão atual. O checkout original da etapa 3.1 e seu ZIP de recuperação foram reconferidos. Os logs, as capturas, o auxiliar de ensaio WSS e o ZIP Windows ficam fora do checkout. A entrega não envolve serviços contratados, contas externas ou implantação pública.

### Comandos executados para a infraestrutura e conferência

Além das regressões e da exportação acima, os comandos centrais foram executados conforme abaixo. `$Evidencias` é a pasta `validacao` ao lado do checkout.

```powershell
git ls-remote origin refs/heads/develop
git log --first-parent --oneline -10 origin/develop
git show b58abec -- scenes/itens/item_box.tscn
git show origin/develop:scenes/itens/item_box.tscn
git check-ignore tools/online_tube/.env tools/online_tube/secrets/turn_secret
docker desktop start --timeout 20
docker compose --env-file tools/online_tube/.env.example -f tools/online_tube/compose.yaml config --quiet
docker compose --env-file tools/online_tube/.env.example -f tools/online_tube/compose.yaml build tracker coturn
docker compose --env-file tools/online_tube/.env.example -f tools/online_tube/compose.yaml up -d --wait
node --check tools/online_tube/turn/turn_credentials.mjs
bash -n tools/online_tube/tracker/entrypoint.sh
bash -n tools/online_tube/turn/entrypoint.sh
python -B "$Evidencias/test_local_wss.py" $Godot "$Evidencias/caddy.exe"
git diff --check
git diff --cached --check
git diff HEAD --check
```

Os ensaios em processos locais usaram o Caddy 2.10.2, o tracker Godot 4.7.2 e o Node disponível na máquina. O auxiliar verificou a configuração original do Caddy e adaptou portas e endereços locais para a execução fora do Docker. O teste de expiração no Coturn tem comandos próprios no roteiro de validação.

Os três comandos `git diff` retornaram 0. A verificação com `git diff --no-index --check` também cobriu os 16 arquivos não rastreados, incluindo os arquivos da etapa anterior preservados.

### Arquivos modificados em relação ao ponto de recuperação

- `docs/multiplayer/online_infrastructure.md`
- `scripts/network/online_tube_transport.gd`
- `tests/multiplayer/run_lan_items_tests.py` e `tests/multiplayer/run_lobby_tests.py`
- `tools/online_tube/.env.example`, `tools/online_tube/.gitignore` e `tools/online_tube/compose.yaml`
- `tools/online_tube/tracker/Caddyfile`, `tools/online_tube/tracker/Dockerfile` e `tools/online_tube/tracker/tube_tracker.gd`
- `tools/online_tube/turn/.dockerignore`, `tools/online_tube/turn/Dockerfile`, `tools/online_tube/turn/entrypoint.sh`, `tools/online_tube/turn/turn_credentials.mjs` e `tools/online_tube/turn/turnserver.conf`
- `tools/package_online_windows.py`


### Validação com Docker Desktop

A segunda execução usou a cópia gravável de `feat/56-online-tube` em `fb9839f7bc7dfaf4c85fecf6e6eb94b453abc866`, com todas as alterações da primeira execução. O ZIP de recuperação da etapa 3.1 foi preservado. O host usou Docker Engine 28.4.0, Compose 2.39.2, Linux via WSL2, 16 CPUs e 15,56 GiB de memória. Os containers `tatu-anvil-test`, `anvil` e `tatu-pg` já estavam encerrados na inspeção inicial. Foram registrados IDs e estados antes do ensaio.

O projeto Compose `pbr56-etapa4a-local-20270102` publicou o Caddy somente no loopback do Windows, nas portas TCP 18080 e 18443. O Coturn escutou em `192.0.2.1:3478` numa rede exclusiva no daemon Linux, usando as portas de relay configuradas. Os quatro serviços ficaram saudáveis. As imagens do tracker e do Coturn foram construídas nesse daemon. Caddy e API utilizaram as imagens declaradas no Compose. A CA temporária do Caddy foi confiada explicitamente no Godot durante o ensaio. O cliente Windows obteve WSS por `127.0.0.1` após timeout usando `localhost` com o bind IPv4 do laboratório.

A primeira prova de alocação autenticou no Coturn e recebeu um endereço de relay. O `ChannelBind` IPv4 foi recusado com 403. O log do servidor apontou a faixa de negação iniciada em `::`. No Coturn 4.6.1, esse extremo é tratado como endereço coringa e a comparação entre famílias alcança endereços IPv4. A correção removeu a faixa no serviço IPv4 exclusivo e preservou as demais negações. O entrypoint exige endereço IPv4 e configura explicitamente o endereço de relay na mesma família. [Comparação de endereços no Coturn 4.6.1](https://github.com/coturn/coturn/blob/4.6.1/src/client/ns_turn_ioaddr.c#L399-L428).


| Escopo | Resultado no Docker Desktop |
| --- | --- |
| Build e saúde | Build do tracker e Coturn com código 0. Após a subida, os quatro serviços atingiram `healthy`. O tracker verificou o SHA-256 do binário Linux no build. |
| Caddy e tracker Tube | Health HTTP 200. TLS com a CA local e WSS em `/tube` aceitaram anúncio, entrada de um segundo peer e reabertura após a saída do host. Upgrade para rota inválida, requisição sem upgrade e quadro binário foram rejeitados. |
| Conexão direta | Clientes Godot Windows trocaram dados por WebRTC com o tracker WSS em containers e com STUN e TURN desativados. Lobby de dois, saída do host e limpeza passaram. |
| Lobby e corrida | Seis jogadores entraram, a sétima entrada foi recusada e a grade completa iniciou. O cenário de três voltas confirmou HUD na terceira volta, 19 checkpoints por finalista, resultado e ordem de chegada coerentes nos dois clientes e desconexão antes e depois da chegada. |
| Itens e IA | Os quatro itens foram exercitados, inclusive uso concorrente com seis jogadores. Passaram coleta, SFX, HUD, respawn, rejeições de autoridade, nitro, escudo, óleo e guaxinim. Quatro karts de IA foram replicados. A primeira execução do cenário de itens usados pela IA excedeu o tempo ao aguardar a terceira volta. O reteste passou com a mesma configuração e confirmou coleta, uso dos quatro itens, colisão com os dois perigos e limpeza. |
| Regressões | LAN e single-player passaram nas suítes de lobby, corrida completa, menus, sincronização e itens aplicáveis. A suíte de áudio single-player passou. O lobby Online passou também com tracker privado do runner. A matriz de jogo acima foi executada separadamente com o tracker do Compose. |
| Autenticação Coturn | Depois da correção, credenciais emitidas pela API HTTPS autenticaram uma alocação IPv4, e o destino de eco recebeu os cinco datagramas. Destino IPv4 privado foi recusado com 403 e alocação IPv6 com 440. A tentativa auxiliar com `turnutils_uclient -y` autenticou, mas perdeu os datagramas no modo de autoeco. A prova de eco com peer separado e a corrida Godot passaram. |
| Relay obrigatório | Dois clientes Godot Linux rodaram em containers auxiliares. Regras UDP nos namespaces impediram tráfego direto e só permitiram o gateway IPv4 do Coturn. Sem TURN, a sala foi anunciada por WSS, porém o segundo cliente não conectou. Com TURN e credenciais HTTPS, a corrida completou três voltas, publicou a classificação nos dois clientes e limpou a sessão. A captura no host da corrida registrou 1.012 datagramas UDP com a porta 3478 do Coturn. |
| Proteções | A API permitiu 12 emissões por IP e retornou 429 com `Retry-After` na 13ª via Caddy, mesmo com variação no cabeçalho de origem enviado pelo cliente. Também rejeitou método, corpo e `Origin` inválidos. O limite global foi confirmado na interface interna da API com 120 origens simuladas e resposta 429 na 121ª. O tracker aceitou 36 sockets WSS, recusou o 37º e encerrou conexões que excederam a cota de quadros ou enviaram quadro acima de 16 KiB. |
| Expiração | O emissor foi recriado temporariamente com validade de 30 s. A mesma credencial validou o eco antes do prazo e falhou ao solicitar nova alocação depois. O cliente não recebeu endereço de relay, e o Coturn registrou a recusa de autenticação para aquele mesmo usuário. O primeiro auxiliar procurava no cliente um código de erro que a ferramenta não imprime nesse caso. A repetição correlacionou o resultado com o log do servidor. |
| Reinício e limpeza de sessões | Os quatro serviços reiniciaram e voltaram a `healthy`. O socket ativo foi encerrado, o mesmo código de sala funcionou novamente, o emissor retornou HTTP 200 e a sinalização repetiu os testes de rejeição e limpeza. A primeira tentativa do auxiliar usava um peer que não podia criar sala. A repetição usou o identificador do host. |

A corrida automatizada aciona os checkpoints pela fixture do jogo. Condução manual, confiança em certificado de CA pública, DNS público e comunicação real entre redes distintas ainda exigem revisão humana. As regras de rede e os endereços do ensaio pertenciam ao mesmo daemon local. Física, balanceamento e áudio do jogo foram preservados.

### Comandos e evidências da execução com Docker

Os arquivos do ensaio estão em `validacao/docker-etapa4a` ao lado do checkout. O override define a rede exclusiva, os endereços do laboratório e as portas de loopback. Para reproduzir o ensaio, forneça um segredo temporário no caminho indicado pelo override e use a CA local gerada pelo Caddy para os clientes de teste.

```powershell
$Evidencias = Join-Path (Split-Path $PWD.Path) 'validacao/docker-etapa4a'
$Docker = 'C:/Program Files/Docker/Docker/resources/bin/docker.exe'
$Engine = @('--host', 'npipe:////./pipe/dockerDesktopLinuxEngine')
$Lab = 'pbr56-etapa4a-local-20270102'
$Compose = @('compose', '--project-name', $Lab, '--env-file', 'tools/online_tube/.env.example', '-f', 'tools/online_tube/compose.yaml', '-f', "$Evidencias/compose.lab.yaml")
& $Docker @Engine @Compose build tracker coturn
& $Docker @Engine @Compose up -d --wait
& $Docker @Engine @Compose ps
& $Docker @Engine @Compose build coturn
& $Docker @Engine @Compose up -d --wait --no-deps coturn
& $Docker @Engine stats --no-stream --format '{{json .}}' "$Lab-tracker-1" "$Lab-caddy-1" "$Lab-turn-api-1" "$Lab-coturn-1"
python -B "$Evidencias/verify_windows.py" network
python -B "$Evidencias/verify_windows_ip.py" game
python -B "$Evidencias/verify_ai.py" ai
python -B "$Evidencias/verify_relay.py" relay
python -B "$Evidencias/verify_tracker_limits.py" limits-wire
python -B "$Evidencias/verify_windows.py" limits
& $Docker @Engine @Compose restart turn-api
Get-Content -LiteralPath "$Evidencias/global-rate.js" -Raw | & $Docker @Engine @Compose exec -T turn-api node -
python -B "$Evidencias/verify_restart.py" restart
$env:PBR_TURN_TTL_SECONDS = '30'
try {
    & $Docker @Engine @Compose up -d --wait --no-deps --force-recreate turn-api
    python -B "$Evidencias/verify_turn_correlated.py" expiry
} finally {
    Remove-Item Env:PBR_TURN_TTL_SECONDS
    & $Docker @Engine @Compose up -d --wait --no-deps --force-recreate turn-api
}
```

Os auxiliares executam as fixtures de lobby e corrida, registram a ordem dos cenários e redigem as credenciais dos logs do cliente. Para o relay, `verify_relay.py` pressupõe os dois auxiliares Godot, a CA local confiável e as regras UDP já aplicadas aos namespaces de teste. A prova de autenticação usa `turnutils_uclient` e um `turnutils_peer` separado. As regressões LAN, Online e single-player usaram os runners listados na seção de regressões com os modos correspondentes. Os resultados consolidados estão em `regressoes-status.log`.

### Consumo observado

O `docker stats` coletou 146 amostras por serviço em cerca de 16 minutos. A janela inclui períodos ociosos, lobbies, corridas, limites e reinicializações. O I/O de rede mostra os máximos dos contadores acumulados exibidos pelo Docker nas instâncias amostradas.

| Serviço | CPU mediana / pico | RAM mediana / pico | Rede entrada / saída |
| --- | ---: | ---: | ---: |
| Tracker | 0,39% / 3,56% | 35,72 / 37,72 MiB | 327 / 205 kB |
| Caddy | 0,00% / 2,30% | 16,09 / 21,32 MiB | 657 / 840 kB |
| API TURN | 0,01% / 2,84% | 17,39 / 19,46 MiB | 9,8 / 8,2 kB |
| Coturn | 0,01% / 2,93% | 6,84 / 11,22 MiB | Modo host, sem contador por container |

O `tcpdump` complementou a medição do Coturn. No cliente que hospedava a corrida com relay obrigatório, registrou 528 datagramas e 78.390 bytes enviados ao Coturn e 484 datagramas e 50.321 bytes recebidos, em cerca de 14,15 s. O outro cliente registrou oito datagramas e 872 bytes na porta 3478. Os valores somam apenas o payload UDP capturado nessa porta. A estimativa de banda e custo da VPS continua baseada no benchmark de cinco minutos e seis jogadores descrito acima.

### Encerramento e conferência

Foram removidos os auxiliares do rótulo `pbr56.lab=pbr56-etapa4a-local-20270102` e executado `docker compose down --volumes` com o nome e os arquivos do projeto isolado. A inspeção final confirmou zero containers com os rótulos do laboratório. IDs, estados e horários dos três containers de outros projetos coincidiram antes e depois. O segredo efêmero e a configuração temporária de confiança no checkout foram removidos.

Nesta validação, foram alterados apenas `docs/multiplayer/online_infrastructure.md` e `tools/online_tube/turn/turnserver.conf`. A branch e o ponto de recuperação da etapa 3.1 foram conferidos novamente. `git diff --check`, `git diff --cached --check` e `git diff HEAD --check` retornaram 0. A verificação por `git diff --no-index --check` cobriu também os arquivos não rastreados.
