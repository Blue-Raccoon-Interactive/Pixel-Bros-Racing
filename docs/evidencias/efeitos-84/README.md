# Efeitos de corrida · #84

[Assistir ao comparativo de 12 segundos](antes-depois.mp4)

À esquerda está a develop em `521d12c`. À direita estão os efeitos novos. A faixa de áudio é a da direita. A demonstração usa as seis cenas de kart do jogo em uma pista de teste com posições programadas. O roteiro isola a apresentação visual e usa os sinais de largada, classificação e chegada. As chamas do nitro já existiam na versão anterior.

| Trecho | O que observar |
| --- | --- |
| 0–2 s | Poeira nas rodas traseiras ao sair do repouso |
| 2–4 s | Folhas ao atravessar a grama |
| 4–7 s | Linhas de velocidade e som após o ganho de posição |
| 7–9 s | Faíscas e tremor curto na barreira superior |
| 9–12 s | Chegada em primeiro lugar e confetes |

## Custo por quadro

Godot 4.7.2, Windows, OpenGL Compatibility, Radeon Graphics, janela de 960 × 540, VSync desligado. Três execuções por versão sem gravação, com o driver de áudio Dummy. O teste usa um passo fixo de 1/30 s e mede o tempo real entre quadros, descartando os 12 primeiros. Os tempos não estimam o FPS de uma corrida com física, IA e rede completas.

| Versão | Medianas em ms | Mediana dos p95 em ms |
| --- | --- | --- |
| Antes | 1,107 / 1,131 / 1,114 | 1,556 |
| Depois | 1,274 / 1,348 / 1,355 | 1,982 |

A diferença entre as medianas foi de 0,234 ms por quadro. O pico observado foi de 18 partículas por kart, com limite de 32. A comemoração usa dois emissores de 48 confetes, uma vez por vitória.

## Como repetir

Para comparar, use o mesmo `tools/preview_race_effects.gd` nas duas revisões após importar o projeto. Execute na raiz de cada cópia com o Godot disponível no PATH.

```sh
godot --windowed --resolution 960x540 --disable-vsync --fixed-fps 30 --audio-driver Dummy --script tools/preview_race_effects.gd
```

O script imprime os tempos em microssegundos. Para gravar, troque `--audio-driver Dummy` por `--write-movie corrida.avi`. Use os primeiros 360 quadros. Os quadros restantes permitem ao mixer liberar as vozes antes de encerrar.

## Validação em jogo

- A preferência **Opções → Vídeo → Tremor da câmera** pertence ao piloto local. Todos os participantes da LAN precisam usar o protocolo v9.
- A suíte de corrida LAN em modo headless usa processos Godot separados na mesma máquina. O teste de contato mantém o host acelerando contra a parede e verifica uma única batida, retorno da câmera à origem e isolamento da câmera do cliente. Em seguida o cliente colide.
- No single-player, o teste completa três voltas por checkpoints e usa o botão de repetir. A nova corrida começa sem confetes, partículas, deslocamento de câmera ou áudio de ultrapassagem.
