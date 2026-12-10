// Os números calibráveis do motor (D28, tarefa 30.6): cada um tem uma definição só, aqui. `Recursos/Skills/limiares.json` os repete com origem e
// data, e `rm_diagnostico("limiares_do_motor")` devolve os valores abaixo para um teste ligar o JSON ao que o motor usa de verdade. Os parâmetros de
// método que espelham os scripts da triagem (janelas, hops, tamanhos de FFT, tabela de bandas, faixa do pYIN, grade de 8 compassos) não são limiares e ficam nos
// arquivos que os usam.
#pragma once

namespace remix::calibraveis {

// Detector de pausas da voz (`_DetectorDePausas` do Python, usado nos detalhes da análise): limiar abaixo do P95 do envelope de 10 ms e pausa mínima.
inline constexpr double LIMIAR_DA_VOZ_DB = -24.0;
inline constexpr double PAUSA_MINIMA_S = 0.12;
// A faixa de presença da voz: o SMR por compasso e a banda `presenca_1600_4000`.
inline constexpr double PRESENCA_DE_HZ = 1600.0;
inline constexpr double PRESENCA_ATE_HZ = 4000.0;
// Compasso sem voz ou sem camada nova (RMS abaixo de -80 dBFS) não tem choque.
inline constexpr double RMS_MINIMO_DO_CHOQUE = 1e-4;
// m6: a emenda não conta quando o redor da voz fica tantos dB abaixo do P95 do envelope.
inline constexpr double VOZ_QUIETA_DB = 30.0;
// m7: as janelas de 10 ms que entram na redução de ganho do limiter e no dono do grave, a até tantos dB do maior nível; e o corte do grave.
inline constexpr double FAIXA_ATIVA_LIMITER_DB = 30.0;
inline constexpr double FAIXA_ATIVA_GRAVE_DB = 10.0;
inline constexpr double CORTE_DO_GRAVE_HZ = 120.0;
// F-GRAVE-DUCK (tarefa 34.1): o bombeado do 808 sob o kick com a flag, em todo kit. Começam iguais ao do 808 no house do render sem flags
// (0,65 e 60 ms), que a flag leva também ao funk; o A/B da 34.3 decide se ficam.
inline constexpr double GRAVE_DUCK_PROFUNDIDADE = 0.65;
inline constexpr double GRAVE_DUCK_RECUPERACAO_S = 0.06;
// F-GRAVE-SAT-MULTIBANDA (tarefa 34.4): o crossover abaixo do qual a pegada do funk não satura. Começa no corte do grave das métricas v2
// (120 Hz, a fundamental do 808 fica abaixo dele); o A/B da 34.5 decide se fica.
inline constexpr double GRAVE_SAT_CROSSOVER_HZ = 120.0;
// F-MASTER-DINAMICO (tarefa 34.6): a maior redução de ganho que o limiter do master pode aplicar, e o alvo de LUFS do funk com a flag (o house
// segue em -10). O alvo começa no do render sem flags (-8); o A/B da 34.7 decide os dois.
inline constexpr double MASTER_DINAMICO_REDUCAO_MAX_DB = 3.0;
inline constexpr double MASTER_DINAMICO_LUFS_FUNK = -8.0;
// F-VOZ-POR-SECAO (tarefa 34.8): a voz menos a música de cada seção, em Short-term, por kit; começam nos alvos do ganho único do render sem
// flags (0 LU no funk e +1 LU no house, VOCAL_RELATIVO_LUFS do render.py). E quanto a presença (1,6–4 kHz) das camadas novas abaixa com a voz
// ativa: a triagem mediu a voz só 2,8 a 4,3 dB acima do resto na presença, e o ótimo de Vega & Janer é 10 dB. O A/B da 34.9 decide os três.
inline constexpr double VOZ_POR_SECAO_ALVO_FUNK_LU = 0.0;
inline constexpr double VOZ_POR_SECAO_ALVO_HOUSE_LU = 1.0;
inline constexpr double VOZ_DESMASCARAR_DB = 6.0;
// O quanto o ganho da voz de uma seção pode se afastar do ganho único: numa seção quase sem música, o alvo contra ela enterraria a voz.
inline constexpr double VOZ_POR_SECAO_DESVIO_MAX_DB = 6.0;
// F-FX-SEM-SUB (tarefa 34.10): abaixo deste crossover, a sirene, o riser e o molhado dos chops e dos sintes não soam. Começa no corte do grave
// das métricas v2 (120 Hz), o mesmo da F-GRAVE-SAT-MULTIBANDA; o A/B da 34.11 decide.
inline constexpr double FX_SEM_SUB_CROSSOVER_HZ = 120.0;
// F-BREQUE-COM-CAUDA (tarefa 34.12): a cauda do breque só soa acima deste corte, em médios e agudos, e o reverb dela tem este molhado
// (o wet_level do juce::Reverb, de 0 a 1). O design não dá número; o A/B da 34.13 decide os dois.
inline constexpr double BREQUE_CAUDA_CORTE_HZ = 250.0;
inline constexpr double BREQUE_CAUDA_MOLHADO = 0.3;
// F-SWING-VOCAL (tarefa 36.7): a fração do swing da grade que a voz recebe (0 a 1). Com 1, a voz ganha o mesmo atraso das semicolcheias das
// partes novas; o design não dá número, e o A/B da 36.8 decide.
inline constexpr double SWING_VOCAL_FRACAO = 1.0;
// F-CHOPS-LIMITE (tarefa 36.5): o teto da transposição de cada chop, em semitons (o render sem a flag usa 12, o limite do pedalboard). Começa
// em 7, para o chop afinar no máximo uma quinta e soar menos artificial; o A/B da 36.6 decide.
inline constexpr double CHOPS_LIMITE_SEMITONS = 7.0;
// F-ESTICAR-OPCOES (tarefa 36.3): com a flag, o esticamento da voz, da bateria e da harmonia usa o motor R2 (faster) do Rubber Band no lugar do
// R3 (finer), onde as opções por stem (transiente e detector) mudam a saída. 1 escolhe o R2; o A/B da 36.4 escolhe o motor e as opções.
inline constexpr double ESTICAR_OPCOES_MOTOR_R2 = 1.0;
// F-BAIXO-ROBUSTO (tarefa 36.11): abaixo desta confiança (a fração dos quadros do compasso em que o pYIN do stem de baixo soa na classe da nota
// da análise, `baixo[].confianca` dos detalhes), a nota do baixo passa pelo segundo estimador. Começa na metade dos quadros; o A/B da 36.12 decide.
inline constexpr double BAIXO_CONFIANCA_MIN = 0.5;
// F-TOM-CONFIANCA (tarefa 36.13): abaixo desta margem do tom (o r do melhor candidato menos o do segundo, `tom.margem` dos detalhes), os graus
// usam as classes presentes na voz e na harmonia. É o L-TOM-MARGEM que o lint da Q4 vai usar; o A/B da 36.14 decide.
inline constexpr double TOM_MARGEM = 0.05;
// F-GRADE-LOCAL (tarefa 36.9): um bloco de 8 compassos está travado quando o contraste do atraso dele (`grade.blocos[].contraste` dos detalhes)
// chega a este valor; abaixo, a trava cai. É o critério da triagem (m2b) e do portão do atraso da grade (Verificador.contrasteMinimoDaGrade);
// o A/B da 36.10 decide.
inline constexpr double GRADE_LOCAL_CONTRASTE_MIN = 2.0;
// F-AFINACAO-REFERENCIA (tarefa 36.15): a partir deste desvio da afinação de referência (`afinacao_cents` dos detalhes, em módulo), a síntese
// sobe com ela. É o critério com que a triagem de 28/11 descartou a correção ("menos de 5 cents nas duas"), perto do limiar de discriminação de
// altura; o A/B da 36.16 decide.
inline constexpr double AFINACAO_REFERENCIA_CENTS = 5.0;
// F-VOZ-MICRO-QUANT (Frente 2): deslocamento máximo por ataque, janela de captura (acima preserva síncopes) e força de puxada rumo à semicolcheia.
inline constexpr double VOZ_QUANT_MAX_MS = 25.0;
inline constexpr double VOZ_QUANT_CAPTURA_MS = 45.0;
inline constexpr double VOZ_QUANT_FORCA = 0.65;

}  // namespace remix::calibraveis
