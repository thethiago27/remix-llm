# Decisões sobre limiares da análise nativa

Este arquivo registra toda mudança de limiar da porta nativa em relação ao `remixer/analise.py` (critério 47.5): o motivo, o reprocessamento das
referências, a concordância antes e depois e a aprovação do usuário por audição. Sem entrada aqui, nenhum limiar pode mudar.

## Estado na Fase 4

**Nenhum limiar foi mudado.** Todos os valores do `analise.py` estão no C++ como no Python:
`MARGEM_DA_TERCA` = 0,03, `VARIACAO_MAXIMA_ANDAMENTO` = 0,01, `FRASE` = 4, novidade = mediana + 1,5 × MAD, vocal = max(−45 dB, p95 − 20 dB),
energia mínima de acorde e de baixo = 0,1 × p85, bônus do baixo = 0,08, faixa de 1,3 a 3,2 s para o compasso e janela de oitava de 92 a 152 BPM.

## Empates registrados

Os empates ficam em `macos/RemixStudio/Tests/Referencias/analise/empates.json` e não mudam limiar nenhum. Na música sintética há um só tipo:
o último compasso (52) soma os quadros do fim do ISTFT do HPSS (a partir do quadro 4633 a 22.050 Hz com hop 512), em que o sinal é zero ou quase
zero. A janela longa do CQT só enxerga o resto da música pela borda da Hann (peso próximo de 1e-6), e o croma normalizado do quadro depende
do ruído de arredondamento float32 do HPSS e da FFT (vDSP no nativo, pocketfft no NumPy). Nenhuma das duas implementações é "a certa".

| Música | Compasso | Etapa | Nativo | Python | Efeito discreto |
|---|---|---|---|---|---|
| sintetica-completa | 52 | acordes | Sol maior | Si menor | o acorde do último compasso muda |
| sintetica-completa, so-mix, instrumental | 52 | croma por compasso | até 0,16 de diferença | | só o acorde da completa muda |
| as três | todos | correlações das 24 tonalidades | até 0,007 de diferença | | o tom (Dó maior) é igual |

## Músicas reais

Ver o relatório da Fase 4 (`.kiro/reports/fase4-relatorio.md`) para a concordância medida em "Guess" e "Hot & Sexy" contra as metas da seção
"Fidelidade": BPM a 0,1%, início de compasso com mediana de 2 ms, acordes e baixo iguais em 95% dos compassos, limites de seção iguais em 90%
e tom igual.
