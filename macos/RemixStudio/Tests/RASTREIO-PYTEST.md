# Rastreio dos 67 testes pytest (tarefa 27.1)

Cada função de teste de `tests/test_*.py` tem aqui o teste Swift que faz a mesma pergunta, ou o motivo escrito para não ter. São 67 funções e 72 itens coletados: `test_todos_presets_regras_sao_validos_no_schema_e_validacao` roda uma vez por estilo (6). Feito em 2026-12-01 (R6a), no commit do Python da tag `python-referencia`.

Os caminhos são relativos a `macos/RemixStudio/Tests/`. O texto entre aspas é o começo do título do teste Swift.

## Como ler

| Situação | Quer dizer | Quantos |
|---|---|---|
| Igual | um teste Swift faz a mesma pergunta | 35 |
| Novo (R6a) | o teste Swift foi escrito agora, em `RemixCoreTests/RastreioPytestTests.swift`, `RemixMotorTests/RastreioPytestMotorTests.swift` ou `RemixCoreTests/SchemaTests.swift`; o título começa pelo nome do pytest | 19 |
| Paridade | a função do C++ não tem entrada própria; a mesma conta é conferida contra o Python pelas fixtures da Fase 1, em todos os planos ou músicas de referência | 8 |
| Não se aplica | o app não tem a peça do Python (CLI, servidor HTTP, SDK Antigravity); a linha diz o que faz o papel dela no app e onde está o teste | 5 |

## Tabela

### tests/test_antigravity.py

| # | pytest | Teste Swift | Situação |
|---|---|---|---|
| 1 | `test_antigravity_usa_ferramentas_corrige_erros_e_isola_politicas` | `RemixCoreTests/LoopGeminiTests.swift` › "prompts de planejar/revisar e textos exatos das ferramentas batem byte a byte com prompts.json" (o schema da música no `obter_schema_plano`, o "ERROS DE VALIDAÇÃO" e o "OK:" do `registrar_plano`) e "Property 21: … último plano válido e privacidade da chave". O limite de 8 chamadas é o `PlanejadorGemini.limiteDeModeloPadrao`, contado em "chamada malformada envia lembrete, conta no limite de modelo". | Igual. As políticas do SDK (subagentes, `RUN_COMMAND`, `CREATE_FILE`) não se aplicam: o app fala direto com a Interactions API e só declara as duas ferramentas do plano. O modelo padrão é o do catálogo (`gemini-4-hydrogen`), não o do SDK. |
| 2 | `test_antigravity_revisar_e_fallback_json_em_texto` | `LoopGeminiTests` › "extrairJSONDoTexto bate nos 23 casos de planejamento/helpers.json" (o plano dentro de \`\`\`json no texto final) e "prompts de planejar/revisar…" (o "loop de crítica" e os problemas no prompt de revisão); `TransporteGeminiTests` › "payload de store=false e store=true…" (modelo e nível no pedido); `CatalogoGeminiTests` › "Property 22…" | Igual |
| 3 | `test_antigravity_falha_limpa_sem_plano_e_sem_chave` | `LoopGeminiTests` › "falha limpa sem chave, sem candidato (bloqueio) e sem plano válido (PlanoInvalido)"; `CatalogoGeminiTests` › "NivelDeRaciocinio.analisar aceita maiúsculas/espaços e rejeita nível desconhecido" e "PlanejadorGemini valida modelo e nível na construção…" | Igual |
| 4 | `test_carregar_dotenv_e_rotulo_modelos_modernos` | `RemixCoreTests/CofreDeChavesTests.swift` › "importarDeArquivoEnv lê apenas GEMINI_API_KEY e GOOGLE_API_KEY…" (com `export` e aspas) e "fallback de ambiente…"; `CatalogoGeminiTests` (o rótulo "gemini-4-hydrogen [thinking=high]") | Igual. "Não sobrescreve a variável que já existe" não se aplica: a chave vai para o Keychain, e o app não escreve no ambiente do processo. |

### tests/test_gui.py

| # | pytest | Teste Swift | Situação |
|---|---|---|---|
| 5 | `test_montar_pedido_combina_prompt_principal_e_extra` | `RemixCoreTests/SchemaTests.swift` › "paridade de montarPedido contra planejamento/helpers.json" (só o pedido, só o extra, os dois com "Instruções extras", vazios) | Igual |
| 6 | `test_gui_serve_html_e_config` | Não há servidor nem página web: as telas são SwiftUI. O que o `/api/config` dava tem teste: os estilos em `RegrasTests` e `EstudioTests` › "os 6 chips da Direção…" e "os 6 chips são os botões da GUI web…" (contra a cópia de `web_ui.html`); os modelos e níveis em `CatalogoGeminiTests` › "tabela exata do Componente 5…" | Não se aplica |
| 7 | `test_gui_upload_sanitiza_nome_e_rejeita_formato_invalido` | Não há upload HTTP. `PersistenciaTests` › "criar, listar, importarMusica e apagar…" e "rejeita caminhos com .. ou absolutos…" (o arquivo vira `fonte/<último componente do nome>`); `RemixMotorTests/DecodificadorTests.swift` › "arquivo ilegível vira ErroDoMotor.arquivo com a mensagem do plano" (Error Scenario 1). O painel de abrir só aceita áudio. | Não se aplica. Risco: soltar na janela um arquivo que não é áudio (`dropDestination` em `JanelaPrincipalView`) troca a música do projeto, e o erro só aparece na análise. O alvo do app não tem testes. |
| 8 | `test_gui_fluxo_completo_demo_editor_preview_range_midi_e_stems` | `PipelineTests` › "música sintética: as regras nos 6 estilos dão o plano, o render, a crítica e o MIDI do Python…" e "renderizar usa o plano do editor (validado antes do motor) ou a versão atual, e o preview parcial filtra as seções"; `EstudioTests` › "o editor do plano…" e "o player troca entre o remix e o original…"; `MIDITests`; `PreviewParcialTests` | Igual. O HTTP Range 206 e o ZIP não se aplicam: o player lê o WAV direto e os stems saem como WAV em `stems/` da pasta do render. |

### tests/test_plano.py

| # | pytest | Teste Swift | Situação |
|---|---|---|---|
| 9 | `test_camelot` | `ModelosTests` › "camelot e nome das 24 tonalidades" | Igual |
| 10 | `test_plano_das_regras_e_valido_e_usa_o_refrao` | `RastreioPytestTests` › "test_plano_das_regras_e_valido_e_usa_o_refrao…"; também `RegrasTests` › "paridade byte a byte com o Python nas 120 linhas…" | Novo (R6a) |
| 11 | `test_bpm_alvo_e_limitado_para_nao_estragar_o_vocal` | `RegrasTests` › "propriedade: toda análise gerada, todo estilo, todo bpmAlvo em [60, 200]… na faixa confortável" | Igual |
| 12 | `test_validacao_aponta_cada_erro` | `RastreioPytestTests` › "test_validacao_aponta_cada_erro…"; também `ValidacaoTests` › "o corpus de 2.8: 620 casos…" | Novo (R6a) |
| 13 | `test_funk_com_tambor_e_808` | `RastreioPytestTests` › "test_funk_com_tambor_e_808…" | Novo (R6a) |
| 14 | `test_kit_funk_padroes_de_dois_compassos_e_harmonia` | `RastreioPytestTests` › "test_kit_funk_padroes_de_dois_compassos_e_harmonia…" | Novo (R6a) |
| 15 | `test_padrao_de_dois_compassos_alterna` | `RemixMotorTests/PadroesTests.swift` › "casos explícitos: vazio, 16 passos, 32 passos, compassos pares/ímpares/negativos…" | Igual |
| 16 | `test_chops_e_swing` | `RastreioPytestTests` › "test_chops_e_swing…" | Novo (R6a) |
| 17 | `test_swing_atrasa_so_as_semicolcheias_pares` | `RemixMotorTests/GradeTests.swift` › "propriedade: monotonicidade, erro de no máximo 1 amostra por compasso e swing só nas semicolcheias ímpares" (índices 1, 3…, as "pares" do pytest contando de 1) | Igual |
| 18 | `test_fundamental_nao_confunde_harmonico_com_oitava` | `RemixMotorTests/ChopsTests.swift` › "fundamental: reproduz todas as decisões das fixtures T1 e T2 e corrige erros de oitava sintéticos" | Igual |
| 19 | `test_sintes_validacao` | `RastreioPytestTests` › "test_sintes_validacao…" | Novo (R6a) |
| 20 | `test_tom_do_plano_corrige_a_escala` | `RastreioPytestTests` › "test_tom_do_plano_corrige_a_escala…"; também `ModelosTests` › "a semântica do `or` do Plano.de_dict…" | Novo (R6a) |
| 21 | `test_notas_dos_sintes_seguem_os_acordes` | `RastreioPytestMotorTests` › "test_notas_dos_sintes_seguem_os_acordes…"; os valores exatos nos bytes do `MIDITests` | Novo (R6a) |
| 22 | `test_plano_editado_volta_igual_ao_converter` | `PlanosExistentesTests` › "propriedade: um plano válido sobrevive à ida e volta Plano → JSON → Plano" | Igual |
| 23 | `test_llm_recebe_os_erros_e_corrige` | `LoopGeminiTests` › "Property 21…" (o último plano válido vale) e "prompts de planejar/revisar e textos exatos das ferramentas…" (a resposta do `registrar_plano` com os erros) | Igual |
| 24 | `test_llm_desiste_depois_das_tentativas` | `LoopGeminiTests` › "falha limpa sem chave, sem candidato (bloqueio) e sem plano válido (PlanoInvalido)" | Igual |
| 25 | `test_schema_aceita_o_plano_das_regras` | `SchemaTests` › "test_todos_exemplos_validam_contra_schema e test_schema_aceita_o_plano_das_regras…" (o schema estático); também "propriedade (Property 11)…" (o schema da música) | Novo (R6a) |

### tests/test_sprint1.py

| # | pytest | Teste Swift | Situação |
|---|---|---|---|
| 26 | `test_classe_da_nota_aceita_variacoes_e_rejeita_invalido` | `ModelosTests` › "classeDaNota: as 62 entradas do Python, inclusive nulo…"; `RemixMotorTests/ContratoTests.swift` › "classe_da_nota no C++ bate com os 62 casos…" | Igual |
| 27 | `test_validacao_nao_quebra_com_planos_malformados` | `RastreioPytestTests` › "test_validacao_nao_quebra_com_planos_malformados…"; também `ValidacaoTests` › "propriedade: para qualquer JSON, a validação termina sem lançar erro…" | Novo (R6a) |
| 28 | `test_validacao_chops_vazio_nao_mascara_vocal_exposto` | `RastreioPytestTests` › "test_validacao_chops_vazio_nao_mascara_vocal_exposto…" | Novo (R6a) |
| 29 | `test_validacao_stems_e_llm_corrige_com_stems_uvr` | `RastreioPytestTests` › "test_validacao_stems_e_llm_corrige_com_stems_uvr…" (o resumo e a validação); a volta ao modelo em `LoopGeminiTests` › "Property 21…" | Novo (R6a) |
| 30 | `test_llm_trata_json_invalido_e_resposta_vazia` | `LoopGeminiTests` › "prompts de planejar/revisar e textos exatos das ferramentas…" (o "JSON malformado" do `registrar_plano`) e "falha limpa … sem plano válido" | Igual |
| 31 | `test_todos_exemplos_validam_contra_schema` | `SchemaTests` › "test_todos_exemplos_validam_contra_schema…" (os 7 planos de `exemplos/` no schema estático); também `PlanosExistentesTests` › "os 7 planos de exemplos/…" (a validação) | Novo (R6a) |
| 32 | `test_agregar_por_compasso_nao_descarta_bordas` | `RemixMotorTests/CascataDaAnaliseTests.swift` › "o rastro da análise nativa bate com o do Python etapa por etapa…" (as features por compasso) e `AnaliseTests` › "as saídas discretas da análise são as do Python…"; o `RastreioPytestMotorTests` da linha 34 confere um acorde por compasso, inclusive o último | Paridade. A função `agregar_por_compasso` não tem entrada de diagnóstico. |
| 33 | `test_analise_silencio_e_curto_lanca_analise_error` | `AnaliseTests` › "áudio silencioso ou com menos de 1 s dá o erro de análise do Python" | Igual |
| 34 | `test_analise_comecando_em_zero_alinha_todos_compassos` | `RastreioPytestMotorTests` › "test_analise_comecando_em_zero_alinha_todos_compassos…" | Novo (R6a). Achou um defeito: o motor abortava no `segmentar` (leitura fora do vetor com 3 frases). Corrigido em `9ed332f`. |
| 35 | `test_grade_semicolcheias_sem_ataques_e_rotulos_longos` | `CascataDaAnaliseTests` (a grade de semicolcheias, etapa por etapa, nas três variantes sintéticas) | Paridade, em parte. Sem caso próprio: a grade de um áudio sem ataques (o silêncio já para antes, linha 33) e os rótulos depois do Z. `letra_do_rotulo` (`Sources/RemixMotor/analise/secoes.cpp`) é a cópia da `_letra_rotulo` (AA, AB…), sem entrada de diagnóstico, e nenhuma referência passa de 26 rótulos. |
| 36 | `test_resolver_sobreposicoes_nao_quebra_quando_frase_cobre_stutter_inteiro` | `RemixMotorTests/ParidadeDoRenderTests.swift` › "render de cada plano de teste…" (os 8 planos sintéticos têm seções stutter); `LimitesDoRenderTests` | Paridade. `Renderizador::resolverSobreposicoes` (`renderizador.cpp`) segue a função do Python linha a linha, com os mesmos limites; não tem entrada de diagnóstico. |
| 37 | `test_render_silencioso_sem_nan_e_deterministico_com_riser` | `LimitesDoRenderTests` › "planos sorteados, com stems reais e com stems silenciosos…" e "os planos de teste com stems silenciosos…"; `DeterminismoTests` › "dois renders seguidos…" | Igual |
| 38 | `test_chops_em_secao_silenciosa_retorna_vazio` | `ChopsTests` › "Casos de borda: seção silenciosa, duração 0 e trecho < 16 amostras" | Igual |
| 39 | `test_guardas_sintese_instrumentos_e_helpers` | `SinteseTests` › "ruido_branco(4096, 7)… e entradas vazias dão áudio vazio"; `InstrumentosTests` › "sem notas ou com n <= 0 o resultado é silêncio do tamanho do Python…"; `EsticamentoTests` › "helpers fatiarComoNumPy, ajustarTamanho e aplicarFades…" | Igual |
| 40 | `test_bpm_ajustado_fica_dentro_da_faixa_confortavel` | `RegrasTests` › "propriedade: … todo bpmAlvo em [60, 200] … na faixa confortável" | Igual |
| 41 | `test_separacao_cache_sem_colisao_e_multicanal` | `ChaveDeCacheTests` › "Property 20…" (mesmo nome, outro conteúdo, outra chave); `PipelineTests` › "stems prontos só com vocals.wav e instrumental.wav (o caso do UVR)…"; `RemixMotorTests/ConversaoTests.swift` › "estéreo: mono é duplicado e acima de 2 canais ficam os dois primeiros" | Igual |
| 42 | `test_cli_retorna_erro_amigavel_em_entradas_invalidas` | O app não tem CLI. As mensagens do caminho do job: `FilaDeJobsTests` › "um erro do pipeline vira o estado erro com a mensagem…", `AnaliseTests` (silêncio), `DecodificadorTests` (arquivo ilegível), `EstudioTests` › "o editor do plano: JSON malformado diz motivo, linha e coluna…" | Não se aplica |

### tests/test_sprint2.py

| # | pytest | Teste Swift | Situação |
|---|---|---|---|
| 43 | `test_analise_serializacao_roundtrip` | `ModelosTests` › "a análise lida do JSON do Python volta igual…"; `AnaliseTests` › "o JSON da análise tem os mesmos bytes que o Python escreve…" | Igual |
| 44 | `test_analisar_com_cache_reutiliza_e_invalida` | `AnaliseTests` › "analisarComCache analisa uma vez, guarda e depois lê do cache…"; `CacheDeAnaliseTests` › "mudar um byte dos 64 KiB iniciais ou finais… muda a assinatura" | Igual |
| 45 | `test_analise_nao_duplica_hpss_quando_base_e_harmonia_sao_iguais` | `AnaliseTests` › "analisarComCache … base e harmonia no mesmo arquivo são decodificadas uma vez"; `CascataDaAnaliseTests` (as etapas do HPSS contra o Python) | Paridade. O C++ reaproveita o HPSS quando as duas entradas são o mesmo áudio (`analise.cpp`, "HPSS reaproveitado"); nenhum contador de chamadas fica exposto para o teste. |
| 46 | `test_acorde_diminuto_diatonico_no_sinte` | `RastreioPytestMotorTests` › "test_acorde_diminuto_diatonico_no_sinte…" | Novo (R6a) |
| 47 | `test_baixo_cross_bar_e_heranca_quando_nota_indefinida` | `NotasTests` › "propriedade: o baixo fica entre Mi1 e Ré#2 e, com seguir_original, vem do baixo da origem, do acorde ou do recuo de até 3 compassos"; a nota que atravessa a linha do compasso, pelo bus de baixo da `ParidadeDoRenderTests` (os 8 planos sintéticos têm baixo seguindo o original) | Igual (a herança); a sustentação, por paridade |
| 48 | `test_filtro_fechando_no_outro_mantem_cauda_sem_grave` | `EfeitosTests` › "13.8: LadderFilter e varreduras de _varrer_filtro_com_cauda batem com ladder_saidas.npy (SNR >= 60 dB)"; `ParidadeDoRenderTests` (os 8 planos sintéticos têm `filtro_fechando`) | Paridade |
| 49 | `test_808_sidechain_house_vs_funk_e_master_sem_dc` | `ParidadeDoRenderTests` (LUFS por seção e por bus, e o do master, nos 8 planos e nos 2 jobs reais); `EfeitosTests` › "13.9: BrickwallLimiter…" | Paridade. O passa-altas de 28 Hz do master (`master.cpp`, "remove DC") não tem caso próprio com DC; a função não tem entrada de diagnóstico. |
| 50 | `test_bateria_original_corta_grave_com_kick_novo` | `ParidadeDoRenderTests` (os planos `completo_house` e `completo_funk` têm `bateria_original` com kick; LUFS do bus de bateria por seção) | Paridade |
| 51 | `test_stutter_encontra_silaba_quando_comeco_do_compasso_e_silencio` | `ParidadeDoRenderTests` (seções stutter nos 8 planos; bus vocal por seção). `Renderizador::picotar` procura o primeiro ataque audível como o `_picotar`. | Paridade |
| 52 | `test_samples_estereo_timbres_estereo_e_cache_slap` | `PipelineTests` › "os samples do kit vão para 44.100 Hz e mantêm os canais…"; `InstrumentosTests` › "tocar: supersaw, pluck, piano e órgão…", "caixa_de_rolo nas 5 afinações do render e impacto estéreo…" e "nota_slap, notas 28 a 39…"; `SinteseTests` › "nota_de_baixo … e sirene…" | Igual. O `lru_cache` do `nota_slap` não se aplica: é só desempenho do Python; o app confere o valor da nota (`InstrumentosTests`) e que o render sai igual a cada vez (`DeterminismoTests`). |
| 53 | `test_chops_passagem_unica_pyin_extrai_silabas_afinadas` | `ChopsTests` › "BancoDeSilabas (extrair, candidatas, silabas_finais, nota_base, alvo e tocar) bate com todas as fixtures T1 e T2"; `LibrosaTests` › "pYIN contra fixtures…" | Igual |

### tests/test_sprint3.py

| # | pytest | Teste Swift | Situação |
|---|---|---|---|
| 54 | `test_schema_dinamico_restringe_bpm_fontes_e_stems` | `SchemaTests` › "paridade byte a byte de schemaParaAnalise e resumoParaLLM…" e "propriedade (Property 11)…" (mínimo e máximo do BPM, as fontes, a bateria e a harmonia) | Igual. "O schema global não muda" não se aplica: `SchemaDoPlano.base` é um valor imutável. |
| 55 | `test_todos_presets_regras_sao_validos_no_schema_e_validacao` (6 itens) | `RegrasTests` › "paridade byte a byte… nas 120 linhas" e "propriedade: … todo estilo…"; `SchemaTests` › "propriedade (Property 11)… todo plano das regras passa no schema"; `PlanosExistentesTests` (ida e volta) | Igual |
| 56 | `test_preset_regras_sem_harmonia_nao_ativa_harmonia_original` | `RegrasTests` › "propriedade: … todo conjunto de stems geram plano válido…" | Igual |
| 57 | `test_renderizar_com_buses_exporta_stems_e_casa_com_renderizar` | `RastreioPytestMotorTests` › "test_renderizar_com_buses_exporta_stems_e_casa_com_renderizar…"; também `DeterminismoTests` e `ParidadeDoRenderTests` (por bus) | Novo (R6a) |
| 58 | `test_critica_detecta_vocal_exposto_e_choque_harmonico` | `CriticaTests` › "paridade exata contra os 150 casos de planejamento/critica_casos.json" (vocal exposto e "meio tom acima") e "… contra os 8 arquivos de render/sintetica/*.json" | Igual |
| 59 | `test_llm_revisar_envia_critica_e_aplica_schema_dinamico` | `LoopGeminiTests` › "prompts de planejar/revisar…" e "Property 21…"; `SchemaTests` (o schema da música) | Igual |
| 60 | `test_cli_exportar_stems_relatorio_e_estilo` | O app não tem CLI. O mesmo caminho pelo job: `PipelineTests` › "música sintética: as regras nos 6 estilos…" (estilo e crítica), os stems em `stems/` da pasta do render, `EstudioTests` › "o relatorio.json e o render.json gravados voltam…" | Não se aplica |

### tests/test_sprint4.py

| # | pytest | Teste Swift | Situação |
|---|---|---|---|
| 61 | `test_voicing_7_tetrades_diatonicas` | `RastreioPytestMotorTests` › "test_voicing_7_tetrades_diatonicas…" | Novo (R6a) |
| 62 | `test_voice_leading_reduz_saltos_e_preserva_classes` | `RastreioPytestMotorTests` › "test_voice_leading_reduz_saltos_e_preserva_classes…"; também `NotasTests` › "propriedade: a condução de vozes preserva as classes…" | Novo (R6a) |
| 63 | `test_volume_por_camada_validacao_e_efeito_no_render` | `RastreioPytestTests` › "test_volume_por_camada_validacao_e_efeito_no_render (validação)…"; o efeito no render, pela `ParidadeDoRenderTests` (`completo_house` e `completo_funk` têm volumes diferentes de 1; LUFS dos buses de baixo e de sintes por seção) | Novo (R6a), o efeito por paridade |
| 64 | `test_filtrar_secoes_preview_parcial` | `PreviewParcialTests` › "os casos do Python…" e "a mensagem de erro lista as seções disponíveis" | Igual |
| 65 | `test_catalogo_somente_gemini_modernos_e_validacao` | `CatalogoGeminiTests` › "tabela exata do Componente 5…" e "IDs fora do catálogo começando com gemini- são aceitos… outros são rejeitados"; `CofreDeChavesTests` › "fallback de ambiente…" | Igual |
| 66 | `test_exportar_midi_valido_multitrack_com_marcadores` | `MIDITests` › "os bytes são os do exportar_midi do Python…" e "todo plano… dá um SMF formato 1 bem formado com a bateria no canal 10" | Igual |
| 67 | `test_cli_secoes_e_exportar_midi` | O app não tem CLI. `PipelineTests` › "renderizar usa o plano do editor… e o preview parcial filtra as seções" (o plano salvo fica inteiro); `MIDITests` | Não se aplica |

## O que ficou sem caso próprio

Estes pontos só têm a paridade com o Python nas referências, porque a função do C++ não tem entrada de diagnóstico. Criar uma entrada só para o teste é código novo de produção, fora da 27.1.

- Rótulos de seção depois do Z (linha 35).
- O passa-altas do master com DC na entrada (linha 49).
- A contagem de chamadas do HPSS (linha 45).
- A frase que cobre um stutter inteiro (linha 36).
