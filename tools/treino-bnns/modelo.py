"""Arquiteturas causais dos perfis da F-SAT-NEURAL:

- v2 (padrão): `WaveNetStateful` — 13 blocos residuais dilatados híbridos base-2 `(1..32)` + base-3 `(1..729)`,
  `kernel=13`, `canais=8`, `canais_gate=16`, ativação Gated-Softsign (`s / (1 + |s|) * sigmoid(g)`) e condicionamento
  FiLM pelo `drive`. Campo receptivo de 13.873 amostras (~314,6 ms @ 44,1 kHz), exportado em streaming stateful
  (`estado_in_0..12` -> `estado_out_0..12`) sem overlap e com paridade exata contra o passe contínuo em PyTorch.

- v1 (legado, mantido para compatibilidade sob `--v1`): `TCNDeSaturacao` — 9 blocos, `kernel=2`, RF = 512 amostras.

Licença MIT.
"""

import torch
from torch import nn
from torch.nn import functional as F

from contrato import (
    BLOCO,
    CAMPO_RECEPTIVO_MAXIMO,
    CANAIS_GATE_V2,
    CANAIS_V2,
    CONDICAO_V2,
    DILATACOES_V2,
    DILATACOES_V3,
    KERNEL_V2,
)


def campo_receptivo(kernel, dilatacoes):
    """1 + (k - 1) somando todas as convoluções dilatadas."""
    return 1 + (kernel - 1) * sum(dilatacoes)


def softsign(x):
    """Softsign explícito x / (1 + |x|) para rastreamento limpo no CoreML / BNNS Graph."""
    return x / (1.0 + x.abs())


# ---------- v2: WaveNetStateful (Gated-Softsign + dilatações híbridas base-2/base-3) ----------


class BlocoWaveNetStateful(nn.Module):
    def __init__(self, c_in, canais_res, canais_gate, kernel, dilatacao, condicao):
        super().__init__()
        self.c_in = c_in
        self.canais_res = canais_res
        self.canais_gate = canais_gate
        self.esquerda = (kernel - 1) * dilatacao
        self.usa_residuo = c_in == canais_res

        self.conv = nn.Conv1d(c_in, 2 * canais_gate, kernel, dilation=dilatacao)
        # FiLM (escala + deslocamento) para source e gate
        self.film = nn.Linear(condicao, 4 * canais_gate)
        self.bottleneck = nn.Conv1d(canais_gate, canais_res, 1)
        self.atalho = nn.Conv1d(canais_gate, canais_res, 1)

    def _ativar(self, h, cond):
        film = self.film(cond).unsqueeze(-1)  # [B, 4*G, 1]
        G = self.canais_gate
        scale = film[:, : 2 * G]
        bias = film[:, 2 * G :]
        h = h * (1.0 + scale) + bias
        s, g = h[:, :G], h[:, G:]
        z = softsign(s) * torch.sigmoid(g)
        return self.bottleneck(z), self.atalho(z)

    def forward(self, x, cond):
        """Modo treino (sequência inteira): padding causal à esquerda com zeros."""
        h = self.conv(F.pad(x, (self.esquerda, 0)))
        res, skip = self._ativar(h, cond)
        out = (x + res) if self.usa_residuo else res
        return out, skip

    def forward_stateful(self, x, cond, estado_in):
        """Modo streaming (bloco fixo BLOCO): concatena estado_in [1, c_in, esquerda] com x [1, c_in, BLOCO]."""
        x_cat = torch.cat([estado_in, x], dim=-1)
        h = self.conv(x_cat)
        res, skip = self._ativar(h, cond)
        out = (x + res) if self.usa_residuo else res
        # Próximo estado: as últimas `self.esquerda` amostras de x_cat (funciona para esquerda < BLOCO e esquerda > BLOCO)
        estado_out = x_cat[:, :, BLOCO:]
        return out, skip, estado_out


class WaveNetStateful(nn.Module):
    def __init__(
        self,
        canais=CANAIS_V2,
        canais_gate=CANAIS_GATE_V2,
        kernel=KERNEL_V2,
        dilatacoes=DILATACOES_V2,
        condicao=CONDICAO_V2,
    ):
        super().__init__()
        self.canais = canais
        self.canais_gate = canais_gate
        self.kernel = kernel
        self.dilatacoes = tuple(dilatacoes)
        self.condicao_dim = condicao
        self.campo_receptivo = campo_receptivo(kernel, self.dilatacoes)

        self.cond_l1 = nn.Linear(1, 8)
        self.cond_l2 = nn.Linear(8, condicao)

        blocos = []
        for idx, d in enumerate(self.dilatacoes):
            c_in = 1 if idx == 0 else canais
            blocos.append(BlocoWaveNetStateful(c_in, canais, canais_gate, kernel, d, condicao))
        self.blocos = nn.ModuleList(blocos)

        self.mixer_1 = nn.Conv1d(canais, canais, 1)
        self.mixer_2 = nn.Conv1d(canais, 1, 1)
        self.seco = nn.Parameter(torch.tensor(1.0))

        # Inicialização próxima à identidade (y ≈ x no passo 0) para convergência mais rápida e estável em -18 dBFS
        for b in self.blocos:
            b.bottleneck.weight.data.mul_(0.25)
            nn.init.zeros_(b.bottleneck.bias)
            nn.init.zeros_(b.film.bias)
        self.mixer_2.weight.data.mul_(0.05)
        nn.init.zeros_(self.mixer_2.bias)

    def _cond(self, drive):
        h = softsign(self.cond_l1(drive.reshape(-1, 1)))
        return softsign(self.cond_l2(h))

    def formas_dos_estados(self):
        """Lista de formas (1, c_in, esquerda) para estado_in_0..B-1."""
        return [(1, b.c_in, b.esquerda) for b in self.blocos]

    def forward(self, audio, drive):
        """`audio` [B, 1, T] no nível do contrato e `drive` [B, 1, 1] em [0, 1] -> [B, 1, T]."""
        cond = self._cond(drive)
        x = audio
        soma = None
        for bloco in self.blocos:
            x, skip = bloco(x, cond)
            soma = skip if soma is None else soma + skip
        m = softsign(self.mixer_1(softsign(soma)))
        return self.seco * audio + self.mixer_2(m)

    def forward_stateful(self, audio, drive, estados_in):
        """Streaming bloco a bloco: devolve (saida, [estado_out_0..B-1])."""
        if not torch.jit.is_tracing():
            formas = [tuple(e.shape) for e in estados_in]
            if formas != self.formas_dos_estados():  # com um estado a menos, o zip pularia a última camada em silêncio
                raise ValueError(f"os estados {formas} não são os do modelo, {self.formas_dos_estados()}")
        cond = self._cond(drive)
        x = audio
        soma = None
        estados_out = []
        for bloco, est_in in zip(self.blocos, estados_in):
            x, skip, est_out = bloco.forward_stateful(x, cond, est_in)
            soma = skip if soma is None else soma + skip
            estados_out.append(est_out)
        m = softsign(self.mixer_1(softsign(soma)))
        saida = self.seco * audio + self.mixer_2(m)
        return saida, estados_out


def criar_modelo_v3(variante: str) -> WaveNetStateful:
    """A `base` é a arquitetura da v2; a `longa` tem mais uma camada, com dilatação 1.024. As duas seguem o contrato de estados da v2."""
    if variante not in DILATACOES_V3:
        raise ValueError(f"variante desconhecida: {variante} (há {', '.join(DILATACOES_V3)})")
    return WaveNetStateful(dilatacoes=DILATACOES_V3[variante])


class ParaExportarStateful(nn.Module):
    """Wrapper com assinatura plana para torch.jit.trace -> coremltools:
    (audio, drive, estado_in_0, ..., estado_in_{B-1}) -> (saida, estado_out_0, ..., estado_out_{B-1}).
    """

    def __init__(self, modelo: WaveNetStateful):
        super().__init__()
        self.modelo = modelo

    def forward(self, audio, drive, *estados_in):
        saida, estados_out = self.modelo.forward_stateful(audio, drive, estados_in)
        return (saida, *estados_out)


# ---------- v1 (legado): TCNDeSaturacao (overlap-save, RF <= 513) ----------


class Bloco(nn.Module):
    def __init__(self, canais, dilatacao, kernel, condicao):
        super().__init__()
        self.esquerda = (kernel - 1) * dilatacao
        self.conv = nn.Conv1d(canais, 2 * canais, kernel, dilation=dilatacao)
        self.film = nn.Linear(condicao, 4 * canais)
        self.residuo = nn.Conv1d(canais, canais, 1)
        self.atalho = nn.Conv1d(canais, canais, 1)
        self.canais = canais

    def forward(self, x, condicao):
        h = self.conv(F.pad(x, (self.esquerda, 0)))
        film = self.film(condicao).unsqueeze(-1)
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
        self.seco = nn.Parameter(torch.tensor(1.0))

    def forward(self, audio, drive):
        condicao = self.condicao(drive.reshape(-1, 1))
        x = self.entrada(audio)
        soma = None
        for bloco in self.blocos:
            x, atalho = bloco(x, condicao)
            soma = atalho if soma is None else soma + atalho
        return self.seco * audio + self.saida(soma)


class ParaExportar(nn.Module):
    """Contrato v1: `audio`, `drive` -> `saida`."""

    def __init__(self, modelo):
        super().__init__()
        self.modelo = modelo

    def forward(self, audio, drive):
        return self.modelo(audio, drive)
