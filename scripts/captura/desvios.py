"""Desvios da spec e observações factuais da Fase 1, gravados no `manifesto.json` para sobreviverem a qualquer resumo de contexto.

Os desvios existem por causa do orçamento das fixtures versionadas (2 MB por arquivo, 25 MB no total, sem WAV nem MP3). As
tarefas de fidelidade da Fase 2 em diante devem ler este bloco antes de assumir o texto da spec. O usuário precisa aceitar os
desvios explicitamente na parada da tarefa 2.12.
"""
DESVIOS_E_OBSERVACOES = {
    "desvios_da_spec": [
        {"tarefa": "2.3", "spec": "sinal a 22.050 Hz (hash e RMS por compasso)",
         "feito": "música sintética: só os 10 s iniciais do sinal em .npy (sinal_22050_inicio_10s.npy) mais o hash do sinal inteiro e o RMS em dB por compasso (etapas.energia); o sinal inteiro só existe nas músicas reais, em local",
         "motivo": "o sinal inteiro tem 9,6 MB; o limite é 2 MB por arquivo"},
        {"tarefa": "2.3", "spec": "refazer a sequência de analisar() chamando as funções privadas na mesma ordem",
         "feito": "roda o próprio analisar() com as funções privadas e as do librosa interceptadas no namespace de chamada; o que nenhuma função devolve (pontuação das 16 semicolcheias, correlações das 24 tonalidades, novidade por deslocamento, pico da autocorrelação, passo a passo do `fundamental`) é recomputado com as mesmas fórmulas e a captura falha se não bater com o resultado real; a análise sem nenhuma interceptação dá o mesmo JSON",
         "motivo": "garante por construção que a sequência é a do Python"},
        {"tarefa": "2.3", "spec": "uma análise da música sintética",
         "feito": "três variantes de stems: completa (vocals+bass+other), instrumental (base == harmonia, o ramo do UVR) e so-mix; arrays pesados só na completa",
         "motivo": "cobrir os ramos do código que o HPSS reaproveitado e o ramo sem vocal exercitam"},
        {"tarefa": "2.4", "spec": "chops da música sintética por seção",
         "feito": "dois trechos de 4 compassos (T1 = compassos 24-27, T2 = 8-11), não seções inteiras da análise; só T1 guarda o sinal a 22.050 Hz. Nas reais: as duas seções com mais voz, inteiras. `tocar`: 7 ajustes de afinação por sílaba (-12, -7, -2, 0, +3, +9, +14 semitons em torno da nota medida), 1 sílaba na sintética (0,2 s) e 3 nas reais (0,3 s)",
         "motivo": "orçamento"},
        {"tarefa": "2.5", "spec": "2 s do vocal sintético passando por cada butter; esticamento sobre sinais de compasso",
         "feito": "butter: impulso 256, ruído (semente 7) 1.024, varredura logarítmica 1.024, senoide de 1 kHz a -20 dBFS 512 e vocal sintético 2.048 amostras (46 ms), em float64; time_stretch e afinação com formantes: entradas estéreo de 0,1 s; efeitos: 0,15 s estéreo (L ruído semente 7 x0,25, R vocal); varreduras do LadderFilter e limiter: 0,3 s",
         "motivo": "27 configurações de butter x 5 sinais x 2 filtros, 45 chamadas de time_stretch e 29 efeitos não cabem no orçamento com sinais longos"},
        {"tarefa": "2.5", "spec": "cada butter registrado em um render e uma análise",
         "feito": "registrado durante a geração da música, uma análise e os renders de completo_house e completo_funk (o kit funk usa outros filtros). A análise não chama butter nenhuma vez. Dos cortes do passa-alta dos chops, que dependem de cada sílaba, entram os 3 primeiros distintos (foram 2)",
         "motivo": "o corte dos chops varia a cada sílaba"},
        {"tarefa": "2.6", "spec": "primeiros 4.096 valores de standard_normal e random() para cada semente usada",
         "feito": "4.096 valores (os dois métodos) para as 12 sementes fixas (1, 2, 3, 4, 7, 11, 12, 13, 14, 21, 22, 23); risers (sementes 100 a 163): 256 valores de standard_normal; supersaw (sementes 1000 + 10*nota + indice, notas 36-100, indices 0-3): 16 valores de random(); piano (sementes 7 + 10*nota + 31*indice): 256 valores de standard_normal; sementes 3, 7 e 100: SHA-256 de 1.000.000 valores. Mais o estado do PCG64 depois de semeado, para achar defeitos no SeedSequence",
         "motivo": "centenas de sementes x 4.096 valores estouram o orçamento"},
        {"tarefa": "2.6", "spec": "nota_808 com três durações; tocar, nota_de_baixo, nota_slap, impacto e sirene",
         "feito": "808: durações de 1.764, 4.410 e 11.025 amostras (0,04; 0,1 e 0,25 s), notas 28-39, longa e seca; baixo e slap: 6.615 amostras; tocar: 6.615 amostras, 5 casos (nota solta, tríade, tétrade, grave, agudo); impacto e sirene: 22.050 amostras",
         "motivo": "a spec não fixa as durações; escolhidas para caber no orçamento"},
        {"tarefa": "2.8", "spec": "regras: 6 estilos x análises de referência x BPM alvo",
         "feito": "versionado: duas análises (a sintética e a `analise_demo` dos pytest) x 6 estilos x 5 BPMs x 2 combinações de stems (todos e voz+other); as músicas reais ficam em local com as mesmas combinações. O corpus de validação tem 620 casos sobre cinco planos base, sorteados com semente fixa",
         "motivo": "orçamento"},
    ],
    "observacoes": [
        "Para chroma_cqt, o estimate_tuning é chamado em librosa.core.constantq (e não em librosa.feature.spectral, como o exemplo do design diz); o tuning de cada chroma_cqt está em etapas.json (`tuning_dos_chroma_cqt`), em fração de bin com 36 bins por oitava (24 no croma do baixo).",
        "remixer/analise.py não chama scipy.signal.butter; os filtros do Python estão em render, chops, instrumentos, sintese e na geração da música sintética (web._gerar_musica_demo).",
        "O demucs 4.1.0 desta instalação carrega os pesos de safetensors do HuggingFace (adefossez/HTDemucs); o checkpoint legado .th que o convert-pth-to-ggml.py exige foi baixado da CDN do demucs para um TORCH_HOME temporário, conferido pelo prefixo do SHA-256 do nome e carregado com weights_only=True liberando só HTDemucs, fractions.Fraction e tipos de escalar e dtype do numpy. O resultado tem 83.994.361 bytes e SHA-256 72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064, iguais ao esperado.",
        "Os pytest são 67 funções de teste e 72 itens coletados (5 vêm de parametrização em test_sprint3.py); os 72 passam.",
        "O render completo do Python com o plano.json dos dois jobs de 27/11 reproduz o remix.wav (PCM_24) bit a bit e o arranjo.mid byte a byte; a análise refeita do Guess é idêntica à do cache de 27/11 e a do Hot & Sexy é idêntica à refeita na triagem.",
        "O número de amostras de um MP3 decodificado pelo libsndfile é menor que `info.frames` dos metadados em 5.440 a 8.946 amostras nas quatro músicas; o Guess emite uma mensagem do libmpg123 ('dequantization failed') ao decodificar. Os dois valores estão em decodificacao.json (local).",
        "Triagem de 28/11: o campo estimate_tuning_cents de m5_afinacao.json está 5 vezes maior que cents reais; m5 não tem script; os argumentos de m6 e m7 usados na rodada de novo foram reconstruídos das saídas; a mediana de SMR do Guess na tabela do design exclui o compasso sem voz (-34,7 dB); o bloco 0-7 de Hot & Sexy tem contraste_agudo 2,24, abaixo da faixa 3-8 citada. Ver triagem-2026-11-28/manifesto.json.",
        "Linha de base de separação do Python (linha-de-base-python.json): `python -m demucs` usa por padrão o dispositivo MPS (GPU do Apple Silicon) quando não há CUDA; os 9,7 s (música sintética, 109 s) e 12,3 s (Guess, 143 s) são da GPU, não da CPU que o demucs.cpp vai usar. O phys_footprint dessas duas medições só vê o processo pai (23 MB); o rss_max_bytes é o do maior descendente. Comparar a Fase 6 com isso em mente.",
        "Rodando de novo, a partir da cópia, os scripts da triagem (m1, m2, m2b, m3, m4, m6, m7), 12 dos 13 JSON saem idênticos aos originais (sem os campos de tempo); o 13º é analise_guess.json, que a triagem original não refez. Isso inclui m6 e m7, cujos argumentos foram reconstruídos das saídas: a reconstrução reproduziu os números originais.",
        "A tarefa 1.2 foi tratada como satisfeita pelo commit que o usuário já tinha feito (fee6cd8), que não contém .env, .claude/settings.local.json nem .stems/.",
    ],
}
