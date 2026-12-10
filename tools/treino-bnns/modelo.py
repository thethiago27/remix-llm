"""A TCN causal dos perfis da F-SAT-NEURAL: blocos residuais dilatados com ativação com portão (WaveNet) e FiLM pelo `drive`.

Com kernel 2 e dilatações 1, 2, 4, ..., 256 (9 blocos), o campo receptivo é 1 + (2 - 1)(1 + 2 + ... + 256) = 512 amostras, dentro das 513
que o overlap-save do motor honra (contrato.CAMPO_RECEPTIVO_MAXIMO). O construtor recusa uma arquitetura que passe disso: o motor erraria em
silêncio nas fronteiras dos blocos.

Licença MIT.
"""

import torch
from torch import nn
from torch.nn import functional as F

from contrato import CAMPO_RECEPTIVO_MAXIMO


def campo_receptivo(kernel, dilatacoes):
    """1 + (k - 1) somando todas as convoluções dilatadas (uma por bloco aqui)."""
    return 1 + (kernel - 1) * sum(dilatacoes)


class Bloco(nn.Module):
    def __init__(self, canais, dilatacao, kernel, condicao):
        super().__init__()
        self.esquerda = (kernel - 1) * dilatacao
        self.conv = nn.Conv1d(canais, 2 * canais, kernel, dilation=dilatacao)
        self.film = nn.Linear(condicao, 4 * canais)  # ganho e deslocamento das 2C saídas da convolução
        self.residuo = nn.Conv1d(canais, canais, 1)
        self.atalho = nn.Conv1d(canais, canais, 1)
        self.canais = canais

    def forward(self, x, condicao):
        h = self.conv(F.pad(x, (self.esquerda, 0)))  # causal: zeros só à esquerda
        film = self.film(condicao).unsqueeze(-1)  # [B, 4C, 1]
        ganho, desvio = film[:, : 2 * self.canais], film[:, 2 * self.canais :]
        h = h * (1 + ganho) + desvio
        a, b = h[:, : self.canais], h[:, self.canais :]
        z = torch.tanh(a) * torch.sigmoid(b)
        return x + self.residuo(z), self.atalho(z)


class TCNDeSaturacao(nn.Module):
    def __init__(self, canais=16, kernel=2, dilatacoes=tuple(2**i for i in range(9)), condicao=32):
        super().__init__()
        rf = campo_receptivo(kernel, dilatacoes)
        if rf > CAMPO_RECEPTIVO_MAXIMO:
            raise ValueError(f"campo receptivo de {rf} amostras: o overlap-save do motor só honra {CAMPO_RECEPTIVO_MAXIMO}")
        self.campo_receptivo = rf
        self.entrada = nn.Conv1d(1, canais, 1)
        self.condicao = nn.Sequential(nn.Linear(1, condicao), nn.Tanh(), nn.Linear(condicao, condicao), nn.Tanh())
        self.blocos = nn.ModuleList(Bloco(canais, d, kernel, condicao) for d in dilatacoes)
        self.saida = nn.Sequential(nn.Tanh(), nn.Conv1d(canais, canais, 1), nn.Tanh(), nn.Conv1d(canais, 1, 1))
        self.seco = nn.Parameter(torch.tensor(1.0))  # o caminho direto da entrada, que a rede só corrige

    def forward(self, audio, drive):
        """`audio` [B, 1, T] no nível do contrato e `drive` [B, 1, 1] de 0 a 1 -> [B, 1, T]."""
        condicao = self.condicao(drive.reshape(-1, 1))
        x = self.entrada(audio)
        soma = None
        for bloco in self.blocos:
            x, atalho = bloco(x, condicao)
            soma = atalho if soma is None else soma + atalho
        return self.seco * audio + self.saida(soma)


class ParaExportar(nn.Module):
    """Os nomes do contrato na exportação: `audio`, `drive` e `saida`."""

    def __init__(self, modelo):
        super().__init__()
        self.modelo = modelo

    def forward(self, audio, drive):
        return self.modelo(audio, drive)
