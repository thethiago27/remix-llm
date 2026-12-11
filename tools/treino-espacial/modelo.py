"""O `CrossStemSpatialTransformer` (tarefa 48.5, design de 10/12/2026, seção 5.3): ~85K parâmetros, atenção entre os 9 slots em cada batida
e convoluções temporais dilatadas (±7 batidas por bloco, ±14 com os dois), condicionado por batida pela `condicao` (FiLM).

A atenção é escrita com matmul e reshape explícitos (sem `nn.MultiheadAttention`), para o CoreML aceitar o eixo T flexível
(`ct.RangeDim(1, 1024)`). A máscara zera o padding antes de cada convolução (também entre as três dilatadas), para a saída das batidas válidas ser a da sequência
cortada, sem padding.

Licença MIT.
"""

import torch
from torch import nn

from contrato_espacial import N_CONDICOES, N_FEATURES, N_PARES, N_SAIDAS, N_SLOTS, SPREAD_MINIMO, TAMANHO_MAXIMO, X_CENTRO_MAXIMO

LARGURA = 64
CABECAS = 4


class AtencaoEntreSlots(nn.Module):
    """Atenção de 4 cabeças sobre os 9 slots, batida a batida, com pré-norma, e a FFN 64 → 128 → 64 (GELU), as duas residuais."""

    def __init__(self, d):
        super().__init__()
        self.d = d
        self.norma1 = nn.LayerNorm(d)
        self.qkv = nn.Linear(d, 3 * d)
        self.saida = nn.Linear(d, d)
        self.norma2 = nn.LayerNorm(d)
        self.ffn = nn.Sequential(nn.Linear(d, 2 * d), nn.GELU(), nn.Linear(2 * d, d))

    def forward(self, x):  # x [B, 9, T, D]
        b, D = x.shape[0], self.d
        h = self.norma1(x).permute(0, 2, 1, 3)  # [B, T, 9, D]
        q, k, v = self.qkv(h).chunk(3, dim=-1)
        dc = D // CABECAS

        def cabecas(z):  # [B, T, 9, D] → [B, T, H, 9, dc]
            return z.reshape(b, -1, N_SLOTS, CABECAS, dc).permute(0, 1, 3, 2, 4)

        q, k, v = cabecas(q), cabecas(k), cabecas(v)
        pesos = torch.softmax(torch.matmul(q, k.transpose(-1, -2)) * (dc ** -0.5), dim=-1)
        a = torch.matmul(pesos, v).permute(0, 1, 3, 2, 4).reshape(b, -1, N_SLOTS, D)  # [B, T, 9, D]
        x = x + self.saida(a).permute(0, 2, 1, 3)
        return x + self.ffn(self.norma2(x))


class ConvolucaoTemporal(nn.Module):
    """Três depthwise k=3 em sequência (dilatações 1, 2 e 4), a projeção pontual, a norma e o portão FiLM pela condição, residual."""

    def __init__(self, d):
        super().__init__()
        self.d = d
        self.convs = nn.ModuleList([nn.Conv1d(d, d, 3, padding=k, dilation=k, groups=d) for k in (1, 2, 4)])
        self.pontual = nn.Conv1d(d, d, 1)
        self.norma = nn.LayerNorm(d)
        self.portao = nn.Linear(N_CONDICOES, d)

    def forward(self, x, condicao, mascara):  # x [B, 9, T, D], condicao [B, T, 4], mascara [B, T]
        b, D = x.shape[0], self.d
        m = mascara[:, None, :, None]
        mt = mascara[:, None, None, :].expand(b, N_SLOTS, 1, -1).reshape(b * N_SLOTS, 1, -1)  # [B·9, 1, T]
        h = (x * m).permute(0, 1, 3, 2).reshape(b * N_SLOTS, D, -1)  # [B·9, D, T]
        for conv in self.convs:
            h = conv(h) * mt  # o padding zerado entre as convoluções: a saída é a da sequência cortada
        h = self.pontual(h).reshape(b, N_SLOTS, D, -1).permute(0, 1, 3, 2)  # [B, 9, T, D]
        h = self.norma(h) * torch.sigmoid(self.portao(condicao))[:, None, :, :]
        return x + h * m


class CrossStemSpatialTransformer(nn.Module):
    """`largura` 64 é o `espacial-atmos-v1`; a 16 só serve à fixture da paridade CoreML do app (o mesmo contrato, poucos KB)."""

    def __init__(self, largura=LARGURA):
        super().__init__()
        assert largura % CABECAS == 0
        self.arquitetura = {"largura": largura}
        d = largura
        self.entrada = nn.Linear(N_FEATURES, d)
        self.slot = nn.Embedding(N_SLOTS, d)
        self.filme = nn.Linear(N_CONDICOES, 2 * d)
        self.atencoes = nn.ModuleList([AtencaoEntreSlots(d) for _ in range(2)])
        self.temporais = nn.ModuleList([ConvolucaoTemporal(d) for _ in range(2)])
        self.cabeca = nn.Sequential(nn.LayerNorm(d), nn.Linear(d, d // 2), nn.GELU(), nn.Linear(d // 2, N_SAIDAS))
        self.register_buffer("indices", torch.arange(N_SLOTS), persistent=False)

    def forward(self, entrada_slots, condicao, mascara):
        """`entrada_slots` [B, 9, T, 24], `condicao` [B, T, 4], `mascara` [B, T] → `saida` [B, 6, T, 5]."""
        x = self.entrada(entrada_slots) + self.slot(self.indices)[None, :, None, :]
        escala, deslocamento = self.filme(condicao).chunk(2, dim=-1)
        x = x * (1 + escala[:, None]) + deslocamento[:, None]
        for atencao, temporal in zip(self.atencoes, self.temporais):
            x = temporal(atencao(x), condicao, mascara)
        y = self.cabeca(x[:, 3:])  # os 6 pares
        return torch.stack([X_CENTRO_MAXIMO * torch.tanh(y[..., 0]),
                            SPREAD_MINIMO + (1 - SPREAD_MINIMO) * torch.sigmoid(y[..., 1]),
                            torch.tanh(y[..., 2]),
                            torch.sigmoid(y[..., 3]),
                            TAMANHO_MAXIMO * torch.sigmoid(y[..., 4])], dim=-1)


def parametros(modelo):
    return sum(p.numel() for p in modelo.parameters())


assert N_PARES == 6
