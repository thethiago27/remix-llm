# Relatório da R12: Q3, flags de voz 36.1, 36.3, 36.5 e 36.7 (só código e testes)

Data: 03/12/2026. Item `it_fd6cdb83`. Início 11:44 (-04); a suíte inteira fechou às 16:52.
Base: `/Users/thiagosouza/remix-llm`, `main` em `412e641` (o fim da R11). Commits locais no `main`, por caminho, um por flag, sem push.
Nenhuma escuta pedida, nenhuma sessão A/B preparada, nenhum teste Swift chama Python, `.env` e Keychain não lidos, nenhum `rm -rf`. Não toquei em `Sources/RemixStudio/Editor/`, `Sources/RemixCore/Editor/` nem nos testes `Editor*`, nem em `.kiro/settings/`, `.impeccable`, `site/`, `DESIGN.md` ou `PRODUCT.md`. Fiz só as 36.1, 36.3, 36.5 e 36.7; as paradas A/B (36.2, 36.4, 36.6, 36.8) ficam `[~]` com as notas, e a 36.9 em diante ficam como estavam.

## 1. Resumo

| Tarefa | O que entrou | Prova | Commit |
|---|---|---|---|
| 36.7 | `F-SWING-VOCAL`: a voz ganha o mesmo atraso das semicolcheias ímpares da grade | `SwingVocalTests` (4): vermelho, depois verde | `d9a9168` |
| 36.5 | `F-CHOPS-LIMITE`: teto da transposição de cada chop e escolha da sílaba mais próxima | `ChopsLimiteTests` (3): vermelho, depois verde | `ea19f5e` |
| 36.3 | `F-ESTICAR-OPCOES`: o esticamento da voz, bateria e harmonia no motor R2 | `EsticarOpcoesTests` (3): vermelho, depois verde | `60024bd` |
| 36.1 | `F-ESTICAR-CONTINUO`: uma passada do Rubber Band por região contínua | `EsticarContinuoTests` (2): vermelho, depois verde | `6119bb3` |
| Propriedades 27 e 28 | cada flag passa sozinha; a 28 roda com as 10 flags, e a 27 segue igual às impressões de antes da Q2 | `SemFlagsTests`, `IsolamentoDasFlagsTests` | nos quatro |
| Suíte inteira | uma vez, depois de todo o código, no `6119bb3` | seção 5 | — |

Marquei `[x]` nas 36.1, 36.3, 36.5 e 36.7, com a nota "Feito em" de cada uma, e deixei a 36 em `[ ]`. As paradas 36.2, 36.4, 36.6 e 36.8 seguem `[~]`, com uma nota do que o A/B vai precisar (seção 8). O commit de docs deste relatório, das marcas e do `design.md` é o último.

Cada flag entrou no catálogo do motor como `experimental`, com o sintoma e os buses:

| Flag | Sintomas | Buses | Calibráveis novos (`limiares.json`, tipo `motor`, "a validar") |
|---|---|---|---|
| `F-SWING-VOCAL` | 1 | `vocal`, master | `L-SWING-VOCAL-FRACAO` 1 |
| `F-CHOPS-LIMITE` | 4, 2 | `chops`, master | `L-CHOPS-LIMITE-SEMITONS` 7 |
| `F-ESTICAR-OPCOES` | 4 | `vocal`, `bateria`, `harmonia`, `chops`, master | `L-ESTICAR-OPCOES-MOTOR-R2` 1 |
| `F-ESTICAR-CONTINUO` | 4 | `vocal`, `bateria`, `harmonia`, `chops`, master | — (mudança de método, sem limiar) |

Os três calibráveis novos estão em `comum/calibraveis.hpp` e no `limiares_do_motor`, e o `LimiaresTests` liga os dois lados.

## 2. O que cada flag faz

### 2.1 36.7: `F-SWING-VOCAL`

A voz esticada fica reta, e o swing da grade atrasa só as partes novas (design, sintoma 1), então os ataques da voz caem fora da grade nova. O design dá duas opções: "limita o swing quando a voz é reta" ou "aplica o mesmo atraso às semicolcheias da voz". Escolhi a segunda, porque a primeira mudaria as partes novas (bateria, baixo, sintes, chops), que a flag não declara — ela declara só `vocal` e master.

Com a flag, dentro de cada compasso a semicolcheia ímpar k vai da posição reta (k/16 de compasso) para a posição com swing ((k + swing·fração)/16); as pares e as bordas do compasso ficam. É uma reamostragem linear por trecho (`render/flags/swing_vocal.cpp`), com as bordas do compasso fixas, então o total de amostras não muda e os compassos emendam sem salto. A fração é `L-SWING-VOCAL-FRACAO` (1 = o mesmo atraso das partes novas). O desvio fica só no bus vocal, depois do ganho e depois do swing da F-VOZ-POR-SECAO, então a flag não toca a música de que saem os ganhos dos outros buses (Propriedade 28). Com swing 0 ou fração 0, a voz não muda.

### 2.2 36.5: `F-CHOPS-LIMITE`

Chops afinados até ±12 semitons a partir de uma nota medida com erro soam artificiais (design, sintomas 4 e 2). Com a flag, a transposição de cada chop para em `L-CHOPS-LIMITE-SEMITONS` (7, uma quinta, no lugar dos 12 do pedalboard) e o chop escolhe a sílaba **mais próxima** do alvo entre **todas** as sílabas da seção (não só as 5 melhores), para afinar o mínimo. `ajusteDeAfinacao` e `BancoDeSilabas::tocar` ganharam o teto (`limiteSemitons`), e `programarChops` ganhou `limiteSemitons` e `todasAsCandidatas`. A nota base da seção continua vindo das 5 melhores sílabas.

Os chops entram na música de que saem os ganhos do fx e da voz, então o render programa os chops duas vezes: a versão sem a flag entra na música dos ganhos (os ganhos de fx e voz não mudam, Propriedade 28), e a versão com a flag vai à saída e ao master. Buses `chops` e master.

### 2.3 36.3: `F-ESTICAR-OPCOES`

A triagem mediu que as opções por stem (transiente e detector) não mudam nada no motor R3 (finer) do Rubber Band e mudam no R2 (faster). Com a flag, o esticamento da voz, da bateria original e da harmonia passa para o R2 (`esticarCompasso(..., r2)` põe `altaQualidade=false`), onde as opções valem; `L-ESTICAR-OPCOES-MOTOR-R2` (1) liga o R2, e o A/B da 36.4 escolhe o motor e as opções por stem. Buses `vocal`, `bateria`, `harmonia`, `chops` e master.

O render estica duas vezes (seção 3): a passada R3 sem a flag dá os ganhos dos buses que a flag não declara (`sintes`, `fx`, `baixo`), e a passada R2 vai à saída e ao master. O mapa do R2 é próprio (`esticadosComFlags_`), porque o cache compartilhado é do R3.

### 2.4 36.1: `F-ESTICAR-CONTINUO`

O render atual estica cada compasso sozinho e os emenda com rampas lineares de 6 ms; as bordas de cada trecho processado afundam o envelope (triagem: queda mediana de −8,3 dB nas emendas com voz de "Hot & Sexy", contra −2,1 dB esticando a seção inteira). Com a flag, cada região de compassos de origem **consecutivos** (a voz normal e em loop, a bateria original e a harmonia sem repetição) é esticada numa passada só do Rubber Band (`Renderizador::regiaoContinua`, chamada por `compassosPorOrigem`), então as emendas internas da região somem. As regiões com corte (stutter, repetição com `%ciclo` que volta atrás) e os chops seguem o compasso a compasso. Buses `vocal`, `bateria`, `harmonia`, `chops` e master; o render estica duas vezes como a F-ESTICAR-OPCOES.

Número do teste (`EsticarContinuoTests`, seção de 8 compassos de voz normal sobre a fonte S2, de 16 compassos): a queda mediana do envelope nas emendas da voz (`emendas_queda_db_mediana` das métricas v2) sobe de **−15,0 para −12,4 dB** com a flag.

## 3. O esticamento duplo (Propriedade 28 das flags de esticamento)

A F-ESTICAR-OPCOES e a F-ESTICAR-CONTINUO mudam a voz, a bateria original e a harmonia, que vêm dos stems. Esses buses entram na base e na música de que saem os ganhos de `sintes` (`ganhoRelativo(sintes, base)`) e `fx` e `vocal` (`ganhoRelativo(..., musica)`). Se esses ganhos seguissem o esticamento com a flag, ela mudaria `sintes`, `fx` e `baixo`, que não declara.

Por isso, com uma flag de esticamento:
- o render monta a base e a música **sem a flag**, como sempre, e tira delas os ganhos de todos os buses;
- uma segunda passada estica a voz, a bateria original e a harmonia **com a flag** (a F-ESTICAR-OPCOES com o mapa do R2; a F-ESTICAR-CONTINUO com `esticarContinuo_` e a região contínua), aplica os mesmos ganhos da passada sem a flag e monta a `musicaComFlags`, que vai ao master; a saída de cada bus é a versão com a flag;
- na segunda passada, os cortes da voz não entram no `resultado_` (`registrarCortes_` falso), que fica o da passada sem a flag.

É a mesma ideia das flags do grave da R10 (a `musicaComFlags`), estendida aos buses dos stems. A F-SWING-VOCAL e a F-CHOPS-LIMITE não precisam da segunda passada inteira: a swing fica só no bus vocal (que não entra nos ganhos), e a chops-limite reprograma só o bus chops.

## 4. TDD: vermelho e verde

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r12/`, com o código de saída da trava em `<passo>.codigo`.

| Passo | Log | Resultado |
|---|---|---|
| 36.7 vermelho | `36.7-vermelho.log` (código 1) | catálogo e as duas primitivas de warp passam; o teste de render falha (a flag não é aplicada no render) |
| 36.7 verde | `36.7-verde.log` (código 0) | 4 testes passam |
| 36.5 vermelho | `36.5-vermelho.log` (código 1) | catálogo e a primitiva `chops_limite` passam; o render falha (flag não aplicada) |
| 36.5 verde | `36.5-verde.log` (código 0) | 3 testes passam |
| 36.3 vermelho | `36.3-vermelho.log` (código 1) | catálogo e "opções mudam no R2, não no R3" passam; o render falha |
| 36.3 verde | `36.3-verde.log` (código 0) | 3 testes passam |
| 36.1 vermelho | `36.1-vermelho.log` (erro de compilação: faltou o include), `36.1-vermelho2.log` (código 1) | catálogo passa; a queda das emendas é igual com e sem a flag (−15,0 dB), e o render não muda |
| 36.1 verde | `36.1-verde.log` (código 0) | 2 testes passam; a queda sobe para −12,4 dB |

Para o vermelho, desliguei o efeito no render com `false &&` na condição da flag (as primitivas puras e o catálogo já passam; só o efeito no render falta), e religuei para o verde. As Propriedades 27 e 28 rodaram depois de cada flag de esticamento (`36.3-prop2728.log`, `36.1-prop2728.log`, código 0), e a 28 sozinha depois das duas de voz (`36.7-prop28.log`, `36.5-prop28.log`).

## 5. Suíte inteira

Uma vez, depois de todo o código, no commit `6119bb3`: `swift test --disable-sandbox` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, pela trava, das 16:33:24 às 16:52:29. Log: `.build/tmp/r12/suite.log`; código de saída 0 em `suite.codigo`; commit em `suite.commit`.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 281 | 73 | 856,9 s | 0 |
| `RemixCoreTests` | 232 | 46 | 284,0 s | 0 |

- Contra a R11 (269 e 232): no motor entraram `SwingVocalTests` (4), `ChopsLimiteTests` (3), `EsticarOpcoesTests` (3) e `EsticarContinuoTests` (2); o núcleo não mudou.
- O catálogo, no motor e no Swift, tem 10 flags: as seis da Q2 mais `F-SWING-VOCAL`, `F-CHOPS-LIMITE`, `F-ESTICAR-OPCOES` e `F-ESTICAR-CONTINUO`.
- Os 23 testes pulados são das suítes ligadas por variável (`REMIX_AUDICAO`, `REMIX_TESTES_LENTOS`, `REMIX_MEDIR`, `REMIX_TESTE_GEMINI`, `REMIX_Q1_PARTE2`), as mesmas da R11.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida. O disco ficou em 14 GB livres no fim, nunca perto do limite de 2 GB.

## 6. Itens protegidos

Retrato antes do meu primeiro build e depois da suíte, em `.build/tmp/r12/antes-*` e `depois-*`.

| Item | Resultado |
|---|---|
| `.stems/` | 337 arquivos, iguais |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | só tamanho, data e inode (68 bytes, inode 31606801), sem ler o conteúdo; iguais |

Os testes novos usam só a música sintética e sinais de teste (um sinal de transientes na 36.3, impulsos na 36.7, listas de sílabas na 36.5). Nenhum importa música nem escreve no armazém do app.

## 7. Trava de build

Todo `swift test` rodou pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com `TRAVA_CHAT`, o PID em `<passo>.pid` e o código em `<passo>.codigo`, e li o código depois de cada rodada. Os códigos foram 0 (verde) ou 1 (teste vermelho ou erro de compilação), nunca 90 a 94 nem 143. Sem espera pela trava (a linha da UI não estava ativa). O Mac não dormiu durante o trabalho.

## 8. O que o A/B vai precisar (36.2, 36.4, 36.6 e 36.8)

Não preparei sessão nem pedi escuta. Em todas, o `prepararAB` só faz renders sem flags: a candidata "com a flag" é código a fazer (renderizar a mesma versão do plano com `flags` e gravar a origem `{"flags": ["F-…"]}`). As notas por parada estão no `tasks.md`; em resumo:

| Parada | O que precisa |
|---|---|
| 36.2 F-ESTICAR-CONTINUO | seção de voz de vários compassos sobre uma fonte longa (emendas internas). A métrica `emendas_queda_db_mediana` mostra a queda, mas não prova a flag. Diferença de artefato na voz esticada (sintoma 4) |
| 36.4 F-ESTICAR-OPCOES | combinações de motor (R2 contra R3) e, no R2, os modos de transiente e detector por stem; hoje só `L-ESTICAR-OPCOES-MOTOR-R2` é constante, e as opções por stem viram calibráveis quando o A/B pedir. Cada combinação pede um build |
| 36.6 F-CHOPS-LIMITE | planos com chops cujo alvo fique longe das sílabas (graus altos), para o teto e a escolha pesarem. O teto (`L-CHOPS-LIMITE-SEMITONS`, 7) é constante: cada valor pede um build |
| 36.8 F-SWING-VOCAL | seção com `swing` > 0 e voz; com swing 0 a flag dá o render sem flags. A fração (`L-SWING-VOCAL-FRACAO`, 1) é constante: cada valor pede um build |

## 9. Decisões e desvios do texto

1. **F-SWING-VOCAL, a opção escolhida.** O design dá "limita o swing" ou "aplica o mesmo atraso". A primeira mudaria as partes novas (fora dos buses declarados), então implementei a segunda: a voz recebe o atraso das semicolcheias ímpares. A fração `L-SWING-VOCAL-FRACAO` (1) deixa o A/B achar se o atraso cheio é demais.
2. **F-CHOPS-LIMITE, a nota base.** A nota base da seção continua vindo das 5 melhores sílabas (qualidade); só a escolha por chop passa a usar todas as candidatas, para pegar a mais próxima do alvo. Assim o teto não puxa a seção toda para uma oitava errada.
3. **F-ESTICAR-OPCOES, os chops no R3.** A flag passa a voz, a bateria e a harmonia para o R2, mas os chops seguem no R3: o `afinarComFormantes` deles precisaria da chave de cache com o motor, e a 36.4 ainda não escolheu as opções por stem dos chops. Os chops ficam declarados (podem mudar), e isso entra quando o A/B pedir. É um `shortcut` no cabeçalho de `esticar_opcoes.hpp`.
4. **F-ESTICAR-CONTINUO, o fator único por região.** Implementei a passada por região com um fator único (a razão entre a origem e o alvo da região), que tira as emendas internas quando os compassos de origem são uniformes (o caso da música de teste). O **mapa de quadros-chave nos inícios de compasso** (que o design pede, para compassos de origem não uniformes não derivarem) e a **emenda de potência complementar nos cortes** entre regiões ficam para depois do A/B — o sintoma medido é a queda nas emendas internas, que o fator único já corrige. É um `shortcut` no cabeçalho de `esticar_continuo.hpp` e no `tasks.md`.
5. **F-ESTICAR-CONTINUO, o alcance.** A passada contínua vale onde os compassos de origem são consecutivos: a voz `normal` e em `loop`, a bateria original e a harmonia sem repetição. O stutter (picotado de propósito) e as repetições com `%ciclo` seguem o compasso a compasso.
6. **O esticamento duplo** (seção 3): a mesma `musicaComFlags` das flags do grave, estendida aos buses dos stems, com os cortes da voz guardados só na passada sem a flag.
7. **`design.md`.** Acrescentei o bloco "Flags da Q3 feitas na R12" ao Componente 12. `requirements.md` não mudou.

## 10. Fora do escopo e riscos

- Não fiz: as paradas A/B (36.2, 36.4, 36.6, 36.8), a 36.9 em diante, sessões, escutas. Nenhum push.
- Risco: nenhuma flag rodou numa música de verdade, só na música sintética e em sinais de teste. A queda das emendas de −15,0 para −12,4 dB é da música sintética; a triagem mediu o efeito maior ("Hot & Sexy") com a voz real.
- Risco: a F-ESTICAR-CONTINUO com fator único deriva a grade em músicas com compassos de origem não uniformes (sem o mapa de quadros-chave); pode piorar o sincronismo onde a triagem achou deriva. O A/B decide, e o mapa é a correção planejada.
- Risco: a F-ESTICAR-OPCOES e a F-ESTICAR-CONTINUO esticam tudo duas vezes; numa música de 5 min isso dobra o tempo do esticamento (a parte mais lenta do render). São flags experimentais, só no A/B.
- Risco: a F-ESTICAR-OPCOES no R2 roda o Rubber Band numa thread de pilha grande; mais lento que o R3.
- Não conferi a tela da Saída com as dez flags: ninguém a abriu.
- O orçamento era de 300 min (desde 11:44); a entrega fechou por volta das 16:55, cerca de 15 min além, quase tudo em espera da suíte inteira e das Propriedades 27/28.

## 11. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs (este relatório, o `tasks.md` e o `design.md`) é o último; ele não precisa sair para o código voltar.

```bash
git revert --no-edit 6119bb3 60024bd ea19f5e d9a9168
```

| Commit | O que desfaz |
|---|---|
| `6119bb3` | a F-ESTICAR-CONTINUO (`regiaoContinua`, `esticarContinuo_`) |
| `60024bd` | a F-ESTICAR-OPCOES (o `r2` do esticamento, `esticadosComFlags_`, `esticarComFlags_`) |
| `ea19f5e` | a F-CHOPS-LIMITE (o teto e a escolha por todas as sílabas) |
| `d9a9168` | a F-SWING-VOCAL (o atraso das semicolcheias da voz) |

Projetos e versões salvos com essas flags passam a ter uma flag fora do catálogo: a Saída mostra a flag para desligar, e o job falha com "Flag desconhecida" até isso.
