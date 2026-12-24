// remix_motor.h: fronteira C entre o RemixCore (Swift) e o RemixMotor (C++20).
// Nenhuma exceção atravessa esta fronteira. Todo handle tem uma função *_destruir.
// Dados estruturados trafegam como JSON UTF-8 nos formatos da seção "Data Models" do design.
#ifndef REMIX_MOTOR_H
#define REMIX_MOTOR_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#define RM_NOEXCEPT noexcept  // toda função da ABI é noexcept no lado C++; o Swift importa o cabeçalho como C
#else
#define RM_NOEXCEPT
#endif

typedef struct RMMotor RMMotor;    // pool de threads e cache de compassos esticados
typedef struct RMJob RMJob;        // progresso e cancelamento de uma operação
typedef struct RMAudio RMAudio;    // áudio float32 planar, imutável depois de selado
typedef struct RMTexto RMTexto;    // string UTF-8 alocada pelo motor
typedef struct RMRender RMRender;  // master, buses e render.json

typedef enum RMStatus {
    RM_OK = 0,
    RM_CANCELADO = 1,
    RM_ERRO_ENTRADA = 2,   // argumento ou JSON inválido (não deveria passar pela validação do Swift)
    RM_ERRO_ANALISE = 3,   // a análise não tem como seguir
    RM_ERRO_ARQUIVO = 4,   // pesos, WAV ou MIDI
    RM_ERRO_MEMORIA = 5,   // std::bad_alloc
    RM_ERRO_INTERNO = 6    // qualquer outra exceção
} RMStatus;

typedef void (*RMProgresso)(void *contexto, double fracao, const char *etapa_utf8);

/// Versão da ABI (inteiro crescente). Mudou o formato de uma função ou de um JSON: sobe.
int rm_versao_abi(void) RM_NOEXCEPT;

// Motor e jobs
RMMotor *rm_motor_criar(const char *config_json) RM_NOEXCEPT;  // {"threads": 7, "cache_compassos_mb": 1024}; NULL se o JSON for inválido
void rm_motor_destruir(RMMotor *motor) RM_NOEXCEPT;
RMJob *rm_job_criar(RMProgresso progresso, void *contexto) RM_NOEXCEPT;
void rm_job_cancelar(RMJob *job) RM_NOEXCEPT;                  // qualquer thread, idempotente
void rm_job_destruir(RMJob *job) RM_NOEXCEPT;

// Texto
const char *rm_texto_utf8(const RMTexto *texto) RM_NOEXCEPT;
void rm_texto_destruir(RMTexto *texto) RM_NOEXCEPT;

// Áudio: o motor é dono da memória
RMAudio *rm_audio_criar(int32_t canais, int64_t amostras, double taxa) RM_NOEXCEPT;  // zerado
float *rm_audio_canal_mutavel(RMAudio *audio, int32_t canal) RM_NOEXCEPT;           // só antes de selar; NULL depois
void rm_audio_selar(RMAudio *audio) RM_NOEXCEPT;
int32_t rm_audio_canais(const RMAudio *audio) RM_NOEXCEPT;
int64_t rm_audio_amostras(const RMAudio *audio) RM_NOEXCEPT;
double rm_audio_taxa(const RMAudio *audio) RM_NOEXCEPT;
const float *rm_audio_canal(const RMAudio *audio, int32_t canal) RM_NOEXCEPT;
void rm_audio_destruir(RMAudio *audio) RM_NOEXCEPT;
// soxr HQ como o soxr_hq do librosa. canais = 1: média dos canais (to_mono);
// canais = 2: estéreo (mono duplicado, acima de 2 fica com os dois primeiros), como Stems.carregar.
RMStatus rm_audio_converter(RMJob *job, const RMAudio *entrada, double taxa, int32_t canais,
                            RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_audio_gravar_wav(const RMAudio *audio, const char *caminho, int32_t bits,  // 16, 24 ou 32 (float)
                             RMTexto **erro) RM_NOEXCEPT;

// Análise e harmonia
typedef struct RMEntradaAnalise {
    const RMAudio *mix;       // obrigatório, qualquer taxa
    const RMAudio *vocal;     // opcional
    const RMAudio *base;      // opcional: bass ou instrumental
    const RMAudio *harmonia;  // opcional: other ou instrumental
    const RMAudio *bateria;   // opcional (ABI 3): drums; só rm_detalhar_analise lê (blocos da grade e força do grave por tempo)
} RMEntradaAnalise;
RMStatus rm_analisar(RMMotor *motor, RMJob *job, const RMEntradaAnalise *entrada,
                     RMTexto **analise_json, RMTexto **erro) RM_NOEXCEPT;
// Só para os testes de fidelidade: a mesma análise, mais o Rastro de diagnóstico {"escalares": {...}, "series": {nome: [...]}} (Algoritmo 7).
RMStatus rm_analisar_diagnostico(RMMotor *motor, RMJob *job, const RMEntradaAnalise *entrada,
                                 RMTexto **analise_json, RMTexto **rastro_json, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_harmonia_do_instrumental(RMMotor *motor, RMJob *job, const RMAudio *instrumental,
                                     RMAudio **harmonia, RMTexto **erro) RM_NOEXCEPT;  // HPSS com margem 4 por canal

// Render, métricas e MIDI
// Callback opcional (ABI 8) para síntese externa de notas/acordes (ex.: AVAudioUnitSampler).
// `instrumento_utf8`: nome exato de `nome(Instrumento)` ou `nome(TimbreDoBaixo)`
//   ("supersaw", "pluck", "piano", "orgao", "pad", "stab", "lead", "acid", "sino", "guitarra",
//    "sintetizado", "808", "slap", "reese", "baixo_eletrico").
// `notas_midi`: alturas MIDI (podem conter parte fracionária com `desvio_semitons`).
// `saida`: quando retorna `true`, deve apontar para um `RMAudio*` selado (criado com `rm_audio_criar`),
//   com `taxa` igual à pedida e 1 canal (baixos) ou 2 canais (camadas de sinte); o motor assume a posse
//   e chama `rm_audio_destruir`. Retornando `false`, o motor usa a síntese C++20 original.
typedef bool (*RMSintetizarNota)(
    void *contexto,
    const char *instrumento_utf8,
    const double *notas_midi,
    int32_t num_notas,
    int64_t duracao_amostras,
    double taxa,
    double desvio_semitons,
    bool acento,
    RMAudio **saida
);

// Loop de áudio do Catálogo de Sons (ABI 9, F-SONS-DO-CATALOGO).
// `id_utf8`: identificador estável do Recurso de Som citado em `secoes[].loops[].id`.
// `audio`: selado, estéreo, 44.100 Hz; obrigatório para cada item da tabela.
// `compassos`: duração musical do loop em compassos 4/4 (1, 2, 4 ou 8).
// `semitons`: transposição em semitons (-12..12).
// `ganho`: ganho de calibração linear (> 0).
// `papel_utf8`: papel padrão ("percussao", "bateria", "baixo", "harmonico" ou "textura").
typedef struct RMLoopDoCatalogo {
    const char *id_utf8;
    const RMAudio *audio;
    int32_t compassos;
    double semitons;
    double ganho;
    const char *papel_utf8;
} RMLoopDoCatalogo;

typedef struct RMStemsDoRender {
    const RMAudio *vocal;            // obrigatório, 44.100 Hz, estéreo
    const RMAudio *bateria;          // opcional
    const RMAudio *harmonia;         // opcional
    const RMAudio *samples[4];       // kick, clap, hat, perc (opcionais, já a 44.100 Hz)
    const RMAudio *bateria_pecas[4]; // kick, snare, toms, cymbals (opcionais, 44.100 Hz estéreo, ABI 7)
    RMSintetizarNota sintetizar_nota; // opcional (ABI 8); NULL = síntese C++20
    void *contexto_sintetizador;      // opcional (ABI 8)
    const RMLoopDoCatalogo *loops;   // opcional (ABI 9): tabela de loops do Catálogo de Sons
    int32_t num_loops;               // opcional (ABI 9): número de itens em `loops`
} RMStemsDoRender;
RMStatus rm_renderizar(RMMotor *motor, RMJob *job, const char *analise_json, const char *plano_json,
                       const RMStemsDoRender *stems, const char *opcoes_json,
                       RMRender **render, RMTexto **erro) RM_NOEXCEPT;
const char *rm_render_json(const RMRender *render) RM_NOEXCEPT;                     // render.json
// metricas-v2.json (Modelo 8, ABI 3) quando opcoes_json pediu "metricas": "v2"; "" sem ele. O render.json não muda com "v2".
// opcoes_json aceita "metricas" só como true, false ou "v2"; qualquer outro valor é RM_ERRO_ENTRADA.
const char *rm_render_metricas_v2(const RMRender *render) RM_NOEXCEPT;
const RMAudio *rm_render_master(const RMRender *render) RM_NOEXCEPT;
const RMAudio *rm_render_bus(const RMRender *render, const char *nome) RM_NOEXCEPT;  // NULL se ausente
void rm_render_destruir(RMRender *render) RM_NOEXCEPT;
// Flags (D22, Modelo 7, ABI 5). O motor tem um perfil só desde a ABI 5: o opcoes_json do rm_renderizar aceita "flags" (ids do catálogo
// abaixo), e "perfil" é RM_ERRO_ENTRADA. Flag desconhecida é RM_ERRO_ENTRADA; a flag sem o pré-requisito fica de fora, com o aviso
// "Flag <id> ignorada: <motivo>.". O render.json traz sempre "flags_efetivas" (na ordem do catálogo) e "avisos". O catálogo:
// {"flags": [{"id": "F-GRAVE-DUCK", "sintomas": [3], "buses": ["baixo", "master"], "altera_analise": false, "estado": "experimental",
// "campos": ["grave"]}]}, na ordem de registro; "estado" é "experimental", "aprovada" ou "padrao_do_v2", e "campos" são os campos de seção
// do formato 2 que só a flag honra (tarefa 34.1: uma chave a mais, sem mudar a ABI).
RMStatus rm_catalogo_de_flags(RMTexto **catalogo_json, RMTexto **erro) RM_NOEXCEPT;
// Detalhes da análise nas opções (ABI 6, tarefas 36.9, 36.11 e 36.13): o opcoes_json do rm_renderizar e o do rm_exportar_midi aceitam
// "detalhes", o objeto do detalhes.json (rm_detalhar_analise) da mesma análise. Só as flags que os leem usam, e sem eles cada uma fica de fora
// com o aviso "Flag <id> ignorada: a análise não tem os detalhes.". "detalhes" que não é objeto (nem null) é RM_ERRO_ENTRADA.
// rm_exportar_midi (ABI 6): opcoes_json (NULL ou "" = {}) aceita as mesmas "flags" do render, resolvidas do mesmo jeito (flag desconhecida e
// "perfil" são RM_ERRO_ENTRADA), e "detalhes". Sem flags, o MIDI sai igual ao de antes, byte a byte; só as flags harmônicas o mudam.
RMStatus rm_exportar_midi(const char *analise_json, const char *plano_json, const char *opcoes_json, const char *caminho,
                          RMTexto **erro) RM_NOEXCEPT;

// Separação e música de teste. Ordem dos stems: drums, bass, other, vocals.
// rm_separar: pesos já verificados por SHA-256; mix selado, estéreo e a 44.100 Hz; stems do tamanho e da taxa do mix.
// opcoes_json (opcional, ABI 2): {"segmentos": 4, "blas_multithread": true}; o padrão é 1 segmento e o BLAS multithread.
// Erro ou cancelamento deixam os quatro stems NULL.
RMStatus rm_separar(RMMotor *motor, RMJob *job, const char *caminho_pesos, const RMAudio *mix, const char *opcoes_json,
                    RMAudio *stems[4], RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_gerar_musica_teste(RMJob *job, RMAudio **mix, RMAudio *stems[4], RMTexto **erro) RM_NOEXCEPT;

// Diagnóstico: chama uma primitiva interna pelo nome (só os testes de fidelidade usam)
RMStatus rm_diagnostico(RMMotor *motor, const char *primitiva, const char *parametros_json,
                        const RMAudio *entrada, RMTexto **saida_json, RMAudio **saida_audio,
                        RMTexto **erro) RM_NOEXCEPT;

// Fases de qualidade (D22). Não alteram o JSON da análise v1 nem o render sem flags.
// Detalhes da análise (Modelo 8): frases e pausas da voz, margem do tom, trava da grade,
// força do grave por tempo, afinação de referência e baixo com segundo estimador.
RMStatus rm_detalhar_analise(RMMotor *motor, RMJob *job, const RMEntradaAnalise *entrada,
                             const char *analise_json, RMTexto **detalhes_json, RMTexto **erro) RM_NOEXCEPT;
// Métricas v2 de qualquer áudio (por exemplo, um remix.wav de fora numa sessão A/B):
// {"secoes": [{"nome": "drop_1", "compassos": 8}, ...], "grade": {"bpm": 120, "inicio_s": 0, "swing": 0},
//  "metricas": ["lufs_integrado", "momentary", "short_term", "true_peak", "plr", "lra", "bandas", "impacto", "emendas", "ataques"]}.
// Sem "metricas", só o LUFS integrado. A saída (ABI 3) é o metricas-v2.json do Modelo 8: {"versao": 1, "global": {...}, "secoes": [...]}.
RMStatus rm_medir_audio(RMMotor *motor, RMJob *job, const RMAudio *audio, const char *opcoes_json,
                        RMTexto **metricas_json, RMTexto **erro) RM_NOEXCEPT;

// AutoMix DSP nativo (ABI 10; ABI 11 acrescenta a timeline e o render do set, e tira rm_automix_masterizar). Todas as operações são puras sobre RMAudio selado e JSON UTF-8.
// rm_automix_eq_3bandas: {"g_low", "g_mid", "g_high": curvas de ganho, "low_hz", "high_hz"} (crossover LR4 + all-pass).
// rm_automix_filtro_svf: o filtro de cor do DJ, {"knob": curva de -1 (passa-baixa) a 1 (passa-alta), "resonance"}.
RMStatus rm_automix_eq_3bandas(const RMAudio *entrada, const char *opcoes_json,
                               RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_filtro_svf(const RMAudio *entrada, const char *opcoes_json,
                               RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_efeito_dj(RMJob *job, const RMAudio *entrada, const char *opcoes_json,
                              RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_warp_rampa(RMJob *job, const RMAudio *entrada, const char *opcoes_json,
                               RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_alinhar_kick(const RMAudio *audio_a, const RMAudio *audio_b, const char *opcoes_json,
                                 RMTexto **resultado_json, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_waveform_rgb(const RMAudio *entrada, int32_t bins,
                                 RMTexto **resultado_json, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_extrair_perfil_batidas(RMJob *job, const RMAudio *audio, const RMAudio *vocal_opcional,
                                           const char *opcoes_json, RMTexto **saida_json,
                                           RMTexto **erro) RM_NOEXCEPT;

// Timeline e render do set (ABI 11). O plano é o JSON do MixPlan (snake_case) e as grades são uma lista de
// {"times", "downbeats", "beats_per_bar"}, uma por faixa. A master do set (fades, LUFS alvo e limitador True-Peak) roda dentro do render.
// rm_automix_compilar_timeline: devolve a timeline (decks, segmentos e janelas, em segundos de saída) como JSON.
// rm_automix_renderizar_set: um RMAudio por faixa (estéreo ou mono), `stems` opcional com um item por faixa (NULL nos campos sem stems).
//   opcoes_json: {"high_quality": true}. O relatório traz lufs, true_peak_db, duration_s, timeline e waveform.
// rm_automix_renderizar_transicao: renderiza só a transição `indice`; `grades_json` tem as duas grades (A e B). O relatório traz também
//   kick_offset_ms e kick_confidence.
// `loops` (ABI 12, opcional): os loops do Catálogo citados em `layers[].sound_id` do plano. O papel, a transposição e o ganho vêm da camada, não
//   da tabela; uma camada sem o loop na tabela fica de fora. Sem camadas, o áudio é idêntico ao da ABI 11.
typedef struct RMStemsDoDeck {
    const RMAudio *vocal;
    const RMAudio *instrumental;
} RMStemsDoDeck;
RMStatus rm_automix_compilar_timeline(const char *plano_json, const char *grades_json, int32_t taxa,
                                      RMTexto **timeline_json, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_renderizar_set(RMJob *job, const char *plano_json, const char *grades_json,
                                   const RMAudio *const *audios, int32_t num_audios,
                                   const RMStemsDoDeck *stems, int32_t num_stems,
                                   const RMLoopDoCatalogo *loops, int32_t num_loops, const char *opcoes_json,
                                   RMAudio **saida, RMTexto **relatorio_json, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_renderizar_transicao(RMJob *job, const char *plano_json, int32_t indice, const char *grades_json,
                                         const RMAudio *audio_a, const RMAudio *audio_b,
                                         const RMStemsDoDeck *stems_a, const RMStemsDoDeck *stems_b,
                                         const RMLoopDoCatalogo *loops, int32_t num_loops,
                                         const char *opcoes_json, RMAudio **saida, RMTexto **relatorio_json,
                                         RMTexto **erro) RM_NOEXCEPT;

// Auditoria do set renderizado (ABI 13): só mede, contra as músicas de origem na taxa do render; os limites ficam no Swift (AuditoriaDoRender).
// rm_automix_auditar_render: recebe o plano, as grades e os áudios do render e o próprio render. O relatório traz grids (a grade contra os
//   ataques da música), solos (atraso da batida no começo e no fim, buracos de volume), windows (atraso de cada deck, volume por quarto e o que as
//   músicas ofereciam, grave), joins (o buraco de cada emenda e o que já havia na música), true_peak_db, clipped_samples e duration_s.
// rm_automix_conferir_grade: {"bpm", "measured_bpm", "fit"}; `fit` perto de 1 é a grade certa.
RMStatus rm_automix_auditar_render(RMJob *job, const char *plano_json, const char *grades_json,
                                   const RMAudio *const *audios, int32_t num_audios, const RMAudio *render,
                                   RMTexto **relatorio_json, RMTexto **erro) RM_NOEXCEPT;
RMStatus rm_automix_conferir_grade(const RMAudio *audio, const char *grade_json,
                                   RMTexto **resultado_json, RMTexto **erro) RM_NOEXCEPT;

// Console DJ em tempo real (ABI 11). Dois decks (0 e 1) com varispeed, EQ de 3 bandas LR4, ganho e crossfader equal-power.
// A prévia é aproximada: não bate amostra a amostra com o render offline. `rm_tr_renderizar` é o único que roda na thread de áudio
// (sem alocar nem travar); os outros vêm da thread principal. `rm_tr_carregar` copia o áudio (selado). Parâmetros do deck:
// 0 tocando (0/1), 1 salto de posição (s), 2 pitch (%), 3 ganho (0..1,5), 4/5/6 EQ grave/médio/agudo (dB, -24..6).
typedef struct RMTempoReal RMTempoReal;
RMTempoReal *rm_tr_criar(double taxa_saida, RMTexto **erro) RM_NOEXCEPT;
void rm_tr_destruir(RMTempoReal *tr) RM_NOEXCEPT;
RMStatus rm_tr_carregar(RMTempoReal *tr, int32_t deck, const RMAudio *audio, RMTexto **erro) RM_NOEXCEPT;
void rm_tr_definir(RMTempoReal *tr, int32_t deck, int32_t parametro, double valor) RM_NOEXCEPT;
void rm_tr_definir_mestre(RMTempoReal *tr, double crossfader, double volume) RM_NOEXCEPT;
double rm_tr_posicao(const RMTempoReal *tr, int32_t deck) RM_NOEXCEPT;
float rm_tr_nivel(const RMTempoReal *tr, int32_t deck) RM_NOEXCEPT;
void rm_tr_renderizar(RMTempoReal *tr, float *esquerda, float *direita, int32_t quadros) RM_NOEXCEPT;

#ifdef __cplusplus
}
#endif

#endif  // REMIX_MOTOR_H
