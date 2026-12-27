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
typedef struct RMLoopDoCatalogo {
    const char *id_utf8;
    const RMAudio *audio;
    int32_t compassos;        // 1, 2, 4 ou 8; 0 numa batida avulsa de `secoes[].batidas`, que toca uma vez (ABI 15)
    double semitons;
    double ganho;
    const char *papel_utf8;
} RMLoopDoCatalogo;

typedef struct RMStemsDoRender {
    const RMAudio *vocal;            // obrigatório, 44.100 Hz, estéreo
    const RMAudio *bateria;          // opcional
    const RMAudio *harmonia;         // opcional
    const RMAudio *bateria_pecas[4]; // kick, snare, toms, cymbals (opcionais, 44.100 Hz estéreo, ABI 7)
    const RMLoopDoCatalogo *loops;   // opcional (ABI 9): tabela de loops do Catálogo de Sons
    int32_t num_loops;               // opcional (ABI 9): número de itens em `loops`
    const struct RMParteDoRender *partes;  // opcional (ABI 17): o som dos instrumentistas, uma parte por músico e seção (F-INSTRUMENTOS)
    int32_t num_partes;              // opcional (ABI 17): número de itens em `partes`
} RMStemsDoRender;

// Os instrumentistas (ABI 17, F-INSTRUMENTOS). O Swift compõe as notas; o motor as interpreta e gera o som.
typedef struct RMParteDoRender {
    int32_t secao;            // índice em plano.secoes
    const char *tipo_utf8;    // "baixo" vai ao bus `baixo`, "teclas" e "pad" ao `sintes` e "bateria" ao `bateria`
    const RMAudio *audio;     // de rm_tocar_instrumento, 44.100 Hz, estéreo; a cauda pode passar do fim da seção
    double volume;
} RMParteDoRender;

typedef struct RMNotaDoInstrumento {
    double inicio_s;          // desde o começo da seção
    double duracao_s;
    double forca;             // 0 a 1
    int32_t altura;           // MIDI
    int32_t articulacao;      // 0 normal, 1 ligada, 2 deslizada, 3 abafada, 4 fantasma
    int32_t peca;             // na bateria, o índice em opcoes_json.pecas; -1 nos outros
} RMNotaDoInstrumento;

/// Toca as notas de uma seção num áudio estéreo de 44.100 Hz. opcoes_json: {"tipo": "baixo", "timbre": "eletrico", "fim_s": número (onde a música
/// para), "cauda_s": número, "semente": inteiro até 2^53, "macros": {nome: 0 a 1}, "pecas": [{nome: número}], "expressao" | "brilho" | "pedal":
/// [[segundos, valor de 0 a 1]]}. O mesmo pedido dá as mesmas amostras.
RMStatus rm_tocar_instrumento(RMJob *job, const RMNotaDoInstrumento *notas, int32_t num_notas, const char *opcoes_json,
                              RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;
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
// {"flags": [{"id": "F-FX-SEM-SUB", "sintomas": [3], "buses": ["chops", "fx", "master"], "altera_analise": false, "estado": "experimental",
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

// Escuta ao vivo do editor de remix (ABI 16). Toca uma partitura de trechos de áudio já prontos e troca de partitura sem parar, com uma fusão de 20 ms.
// Só `rm_escuta_renderizar` roda na thread de áudio (sem alocar nem travar); os outros vêm da thread principal. Posições e durações em amostras.
// O render dá as camadas que ela toca nos buses opcionais "escuta_bateria" (a bateria original sem os loops), "escuta_harmonia" e "escuta_chops",
// com os efeitos de seção; como os espaciais, eles só existem se pedidos em "buses" e ficam fora do render.json.
// rm_escuta_preparar_som: uma volta do loop (ou a batida inteira, com `compassos` 0) como o render a poria no bus. opcoes_json: {"bpm": número,
//   "funk", "na_grade", "comp_estudio", "fx_sem_sub", "reverb_estudio": booleanos, "reverb": o campo do plano}. `*saida` fica NULL, com RM_OK, quando
//   o loop esticaria demais.
// rm_escuta_publicar: o motor guarda só os ponteiros dos áudios (selados). Eles precisam viver enquanto `rm_escuta_em_uso` da série dela
//   der 1; `rm_escuta_recolher` solta as que a thread de áudio já largou. O ponto que tocava vai para `posicao * escala + deslocamento`. `ciclo_fim` maior que `ciclo_inicio` repete o
//   trecho. Em `fim`, a escuta para.
// rm_escuta_misturar: a mesma soma, fora da thread de áudio, para medir e testar.
typedef struct RMTrechoDaEscuta {
    const RMAudio *audio;
    int64_t inicio_na_fonte;
    int64_t posicao;
    int64_t duracao;
    float ganho;
    int32_t fade_entrada;
    int32_t fade_saida;
} RMTrechoDaEscuta;
typedef struct RMPartitura {
    const RMTrechoDaEscuta *trechos;
    int32_t num_trechos;
    int64_t serie;
    int64_t fim;
    int64_t ciclo_inicio;
    int64_t ciclo_fim;
    double escala;
    int64_t deslocamento;
} RMPartitura;
typedef struct RMEscuta RMEscuta;
RMStatus rm_escuta_preparar_som(const RMLoopDoCatalogo *som, const char *opcoes_json, RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;
RMEscuta *rm_escuta_criar(RMTexto **erro) RM_NOEXCEPT;
void rm_escuta_destruir(RMEscuta *escuta) RM_NOEXCEPT;
RMStatus rm_escuta_publicar(RMEscuta *escuta, const RMPartitura *partitura, RMTexto **erro) RM_NOEXCEPT;
void rm_escuta_recolher(RMEscuta *escuta) RM_NOEXCEPT;
int32_t rm_escuta_em_uso(const RMEscuta *escuta, int64_t serie) RM_NOEXCEPT;
void rm_escuta_tocar(RMEscuta *escuta, int32_t tocando) RM_NOEXCEPT;
void rm_escuta_buscar(RMEscuta *escuta, int64_t posicao) RM_NOEXCEPT;
int64_t rm_escuta_posicao(const RMEscuta *escuta) RM_NOEXCEPT;
int32_t rm_escuta_tocando(const RMEscuta *escuta) RM_NOEXCEPT;
void rm_escuta_renderizar(RMEscuta *escuta, float *esquerda, float *direita, int32_t quadros) RM_NOEXCEPT;
RMStatus rm_escuta_misturar(const RMPartitura *partitura, int64_t posicao, int64_t quadros, RMAudio **saida, RMTexto **erro) RM_NOEXCEPT;

#ifdef __cplusplus
}
#endif

#endif  // REMIX_MOTOR_H
