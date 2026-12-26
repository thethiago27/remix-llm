"""O contrato dos modelos da F-SAT-NEURAL com o motor (v1 overlap-save e v2 WaveNet stateful streaming), alinhado com
macos/RemixStudio/Sources/RemixMotor/efeitos/saturacao_bnns.hpp e render/flags/sat_neural.hpp.

Licença MIT, como o resto de tools/treino-bnns.
"""

TAXA = 44_100            # Hz: o render do motor
BLOCO = 2048             # amostras por execução do modelo (`audio` [1, 1, 2048] e `saida` [1, 1, 2048])

# Contrato v1 (overlap-save, legado)
HISTORICO = 512
CAMPO_RECEPTIVO_MAXIMO = HISTORICO + 1

# Contrato v2 (WaveNet stateful streaming, padrão ChromaGlow)
CANAIS_V2 = 8
CANAIS_GATE_V2 = 16
KERNEL_V2 = 13
CONDICAO_V2 = 16
DILATACOES_V2 = (1, 2, 4, 8, 16, 32, 1, 3, 9, 27, 81, 243, 729)  # estágio 1 base-2 (6) + estágio 2 base-3 (7)
CAMPO_RECEPTIVO_V2 = 1 + (KERNEL_V2 - 1) * sum(DILATACOES_V2)   # 13.873 amostras (~314,6 ms @ 44,1 kHz)

# Experimento v3 (plano de 26/12/2026): a interface com estado da v2, com pesos treinados contra pares gravados. A `longa` só acrescenta uma
# camada: o campo receptivo vai de 13.873 amostras (~315 ms) a 26.161 (~593 ms).
DILATACOES_V3 = {"base": DILATACOES_V2, "longa": DILATACOES_V2 + (1024,)}
TRECHO_V3 = 65_536
AQUECIMENTO_V3 = 26_624  # fora da perda nas duas variantes: cobre a memória da longa, e as 38.912 restantes são comparáveis

NIVEL_DE_ENTRADA_DBFS = -18.0  # NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS: o RMS do bus inteiro na entrada do modelo
PERFIS = ("calor", "fita", "clube")
PASTA_DOS_PESOS_V1 = "sat-bnns-v1"
PASTA_DOS_PESOS_V3 = "sat-bnns-v3"  # experimental: a interface é a da v2, e só os pesos mudam
PASTA_DOS_PESOS = "sat-bnns-v2"  # ModelosOpcionais.identificadorDaSaturacao: pasta dentro de sat-bnns-v2.mlmodelc.zip
