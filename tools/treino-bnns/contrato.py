"""O contrato dos modelos da F-SAT-NEURAL com o motor (tarefa 47.9, design de 09/12/2026, Frente E3), os mesmos números de
macos/RemixStudio/Sources/RemixMotor/efeitos/saturacao_bnns.hpp e render/flags/sat_neural.hpp.

Licença MIT, como o resto de tools/treino-bnns.
"""

TAXA = 44_100            # Hz: o render do motor
BLOCO = 2048             # amostras por execução do modelo (`audio` [1, 1, 2048] e `saida` [1, 1, 2048])
HISTORICO = 512          # o motor repete as 512 amostras de antes em cada bloco (overlap-save)
CAMPO_RECEPTIVO_MAXIMO = HISTORICO + 1  # a saída na posição 512 do bloco só pode depender das posições 0 a 512
NIVEL_DE_ENTRADA_DBFS = -18.0  # NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS: o RMS do bus inteiro na entrada do modelo
PERFIS = ("calor", "fita", "clube")
PASTA_DOS_PESOS = "sat-bnns-v1"  # ModelosOpcionais.identificadorDaSaturacao: a pasta que o zip traz, com <perfil>.mlmodelc
