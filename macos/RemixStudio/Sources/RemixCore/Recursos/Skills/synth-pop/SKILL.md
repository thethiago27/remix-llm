---
name: synth-pop
description: Monta remix synth-pop com loops de sintetizador, baixo pulsante e bateria de máquina, e um gancho instrumental entre os refrões, a partir de Max Martin e Oscar Holter em Blinding Lights, Pet Shop Boys e guias do som dos anos 80. Use em pedidos de synth-pop, synthwave pop ou pop anos 80.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-24"
  sintomas: "arranjo-sem-tensao grave-embolado voz-escondida"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano"
---

# Synth-pop

## Quando usar

- Quando o pedido citar synth-pop, synthwave com voz, pop anos 80, retrô ou new wave.
- Quando o gancho do remix for um riff de sintetizador, e não um drop de grave.
- Para pop atual sem cor de época, carregue `pop` no lugar desta.

## O que fazer

### Gancho de sintetizador

- Escolha um loop `harmonico` de sintetizador com um riff marcante e toque-o em seções próprias, logo depois do refrão, sem a voz por cima [heurística · F118]
- Anuncie o gancho cedo, antes do primeiro verso, e traga-o de volta igual, para virar a assinatura da faixa [heurística · F118]
- O plano não escreve melodias de sintetizador: o gancho é o loop escolhido, ou chops da voz quando nenhum servir [manual · direta · F113]

### Arpejo e pad

- Procure um loop de arpejo discreto para o verso e guarde o mais cheio para o refrão [heurística · F118, F124]
- Sustente a harmonia com um loop de `textura` ou pad de volume baixo [heurística · F123]
- Quando o arpejo e o gancho disputarem o mesmo espaço, abaixe o arpejo enquanto o gancho toca [heurística · F116]

### Baixo

- Procure um loop de baixo que pulse em colcheias, compatível com os acordes da fonte [heurística · F118, F123]
- Mantenha uma linha de baixo só; duas linhas ativas brigam entre si [heurística · F123]
- Se o pedido depender de baixo oitavado, busque-o pelas `tags` e diga na justificativa quando a biblioteca não tiver um [manual · direta · F113]

### Bateria de máquina

- Escolha uma bateria simples e constante, com a caixa no dois e no quatro conduzindo o groove [heurística · F118, F124]
- Guarde um loop de `percussao` para o refrão ou para o gancho [heurística · F118]
- Com sons ativos, busque loops de bateria com cara de `LinnDrum`, `DMX`, `606` ou `808` em `buscar_sons` [heurística · F117, F124, F125]
- A caixa com reverb cortado é um som de época, e o plano não tem esse controle: só a prometa se o loop escolhido já a trouxer [manual · direta · F113]

### Andamento e variação

- Um synth-pop veloz pode chegar a `171` BPM, mas só mire nisso quando a original já estiver perto; nos outros casos, respeite a faixa confortável da voz [heurística · F118 · calibrável: L-SYNTH-POP-BPM-RAPIDO]
- Mantenha acordes e bateria quase iguais e varie filtro, transições e pequenas entradas [heurística · F118]
- Termine como começou, com arpejo e pad sem bateria, ou devolva o gancho no fim [heurística · F118]

## O que evitar

- Riff forte por cima da voz do refrão; reserve o gancho para onde a voz para [heurística · F116, F118]
- Encher as viradas de cortes de festival: a transição do estilo é mais discreta [heurística · F118]
- Swing alto, que desfaz o pulso reto de máquina [heurística · calibrável: L-SWING-MAX]
- Repetir a melodia, o riff ou a progressão de uma música citada como se fosse receita [heurística · F103]
- Inventar nome de máquina ou ID de loop que a busca não devolveu [manual · direta · F113]

## Exemplos

- `exemplos/bom-gancho-depois-do-refrao.json`: refrão com arpejo e pad, seguido do gancho sem voz.
- `exemplos/ruim-riff-sobre-a-voz.json`: riff e voz disputando o refrão.
- `references/evidencias.md`: o que cada fonte sustenta, e o que não diz.

## Como conferir

- `inspecionar_analise(harmonia)`: confirme acordes e tom antes de escolher os loops tonais.
- `inspecionar_analise(esticamento)`: confira o BPM pretendido.
- `lint_musical`: responda a `L-SWING-VOZ-RETA`, `L-ESTICAMENTO` e `L-BUILDS-IGUAIS`.
- `previa_secoes`: ouça ou meça a passagem do refrão para o gancho e confirme que a voz continua à frente no refrão.

## Fontes

F103, F113, F116, F117, F118, F123, F124, F125
