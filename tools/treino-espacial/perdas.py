"""As 6 perdas do diretor espacial e a supervisão do `--adm-ref` (tarefa 48.5, design de 10/12/2026, seção 5.3), em lote e diferenciáveis.

Tensores: `saida` [B, 6, T, 5] (x_centro, spread_x, y, z, size), `entrada` [B, 9, T, 24], `condicao` [B, T, 4], `mascara` [B, T].
`L_unmask` e `L_balance` usam as fórmulas das métricas do app (Apêndice A.6), sobre os objetos com o clamp de x (`objetos`): baixar a perda
é subir o `desmascaramento_vocal_medio` e baixar o `desequilibrio_lr_medio` do `atmos.json`.

Licença MIT.
"""

import torch
import torch.nn.functional as F

from contrato_espacial import POSICAO_DO_BED, SLOT_DA_VOZ
from fallback import PRIORS, SIGMA

# os pesos do design, menos o `L_balance`: 1,2 sobre uma razão ao quadrado da ordem de 1e-3 não dava gradiente, e o modelo saía com o triplo
# do desequilíbrio do fallback (0,037 contra 0,012 em 7 minutos); com 30, 0,0087 contra 0,0122 em 4 minutos, sem perder o desmascaramento
# (a Seção 7 do design deixa os pesos exatos ao implementador, desde que o modelo passe nas métricas de aceitação)
PESOS = {"unmask": 2.0, "balance": 30.0, "gravity": 1.5, "arc": 1.5, "smooth": 1.0, "prior": 0.6, "sup": 3.0}
# as faixas do `L_prior` (spread_x, y, z, size) de cada par; None onde o design não fixa a faixa
FAIXAS = (
    ((0.55, 0.85), (0.2, 0.6), (0.25, 0.55), None),  # bateria_aereos
    ((0.65, 0.95), (-0.1, 0.4), (0.2, 0.5), None),  # harmonia_espacial
    ((0.55, 0.95), (-0.3, 0.5), (0.25, 0.7), None),  # sintes_espacial
    (None, None, (0.35, 0.75), None),  # chops_espacial
    (None, (-0.6, 0.1), (0.45, 0.85), (0.4, 0.6)),  # vocal_ambiencia
    (None, None, (0.5, 0.95), None),  # fx
)
# os modificadores de cada papel no arco (largura, dy, dz), os mesmos do palco determinístico; o build tem a subida própria
ARCO = {0: (0.90, -0.15, 0.05), 1: (0.80, 0.10, -0.05), 2: (1.00, 0.0, 0.10), 3: (1.15, -0.05, 0.05), 4: (1.00, -0.25, 0.10), 5: (0.90, -0.20, 0.05)}
SOBEM_NO_BUILD = (2, 5)  # sintes e fx
EPS = 1e-9


def objetos(saida):
    """[B, 6, T, 5] → [B, 12, T, 4] (x, y, z, size), L e R de cada par, com o clamp de x do app."""
    xc, spread = saida[..., 0], saida[..., 1]
    resto = saida[..., 2:5]
    lados = [torch.cat([torch.clamp(xc + s * spread, -1, 1)[..., None], resto], dim=-1) for s in (-1, 1)]
    b, p, t, _ = saida.shape
    return torch.stack(lados, dim=2).reshape(b, 2 * p, t, 4)


def _media(v, m):
    return (v * m).sum() / (m.sum() + EPS)


def _secoes(entrada, mascara):
    """A matriz [B, T, S] de pertença das batidas às seções (a seção abre onde f17 ≥ 0,5) e a contagem de batidas de cada seção."""
    abre = (entrada[:, 0, :, 17] >= 0.5).float()
    abre[:, 0] = 1
    indice = (torch.cumsum(abre, dim=1) - 1).long()  # [B, T]
    s = int(indice.max().item()) + 1
    pertenca = F.one_hot(indice, s).float() * mascara[..., None]
    return pertenca, pertenca.sum(dim=1)  # [B, T, S], [B, S]


def l_unmask(obj, entrada, mascara):
    """Σ O_ij·K_ij / Σ O_ij sobre as fontes ativas, com pelo menos uma dinâmica (bed–bed não tem gradiente)."""
    b, _, t, _ = obj.shape
    bed = torch.tensor(POSICAO_DO_BED, dtype=obj.dtype, device=obj.device).expand(b, t, 3)
    lados = [[bed] for _ in range(3)] + [[obj[:, 2 * p, :, :3], obj[:, 2 * p + 1, :, :3]] for p in range(6)]
    bandas = entrada[:, :, :, :8]
    num = obj.new_zeros(b, t)
    den = obj.new_zeros(b, t)
    for i in range(9):
        for j in range(max(i + 1, 3), 9):
            w = torch.ones(8, dtype=obj.dtype, device=obj.device)
            if i == SLOT_DA_VOZ or j == SLOT_DA_VOZ:
                w[4:6] = 2.0
            o = (w * bandas[:, i] * bandas[:, j]).sum(-1)  # [B, T]
            k = sum(torch.exp(-((p - q) ** 2).sum(-1) / (2 * SIGMA * SIGMA)) for p in lados[i] for q in lados[j]) / (len(lados[i]) * len(lados[j]))
            num = num + o * k
            den = den + o
    return (num * mascara).sum() / ((den * mascara).sum() + EPS)


def l_balance(obj, entrada, mascara):
    """(Σ E_s·x_s)² / (Σ E_s)², E pela feature 8 e x o centro dos dois lados com o clamp (o bed no centro)."""
    e = entrada[:, :, :, 8]
    centros = (obj[:, 0::2, :, 0] + obj[:, 1::2, :, 0]) / 2  # [B, 6, T]
    v = (e[:, 3:] * centros).sum(1) ** 2 / (e.sum(1) + EPS) ** 2
    return _media(v, mascara)


def l_gravity(saida, entrada, condicao, mascara):
    """O grave no chão frontal; o brilho no alto, na medida de `altura`. Frações de potência linear das bandas, pesadas pela atividade."""
    potencia = 10 ** (6 * (entrada[:, 3:, :, :8] - 1))  # [B, 6, T, 8], de volta de (dB + 60) / 60
    total = potencia.sum(-1) + EPS
    grave = (potencia[..., 0] + potencia[..., 1] + 0.5 * potencia[..., 2]) / total
    brilho = (0.5 * potencia[..., 5] + potencia[..., 6] + potencia[..., 7]) / total
    atividade = entrada[:, 3:, :, 9]
    y, z = saida[..., 2], saida[..., 3]
    alvo_do_brilho = 0.25 + 0.5 * condicao[:, None, :, 2]
    v = atividade * (grave * (z ** 2 + 0.5 * (1 - y) ** 2) + brilho * F.relu(alvo_do_brilho - z) ** 2)
    return _media(v.mean(1), mascara)


def alvos_do_arco(entrada, condicao):
    """As metas de spread_x, y e z de cada par em cada batida: os priors, o papel e os três controles (as contas do palco determinístico,
    sem a energia nem o movimento lateral). [B, 6, T, 3]."""
    papel = entrada[:, 0, :, 18:24].argmax(-1)  # [B, T]
    u = entrada[:, 0, :, 16]
    a, h = condicao[..., 0], condicao[..., 2]
    largura = torch.zeros_like(u)
    dy = torch.zeros_like(u)
    dz_base = torch.zeros_like(u)
    for r, (l_, y_, z_) in ARCO.items():
        largura = torch.where(papel == r, torch.as_tensor(l_, dtype=u.dtype), largura)
        dy = torch.where(papel == r, torch.as_tensor(y_, dtype=u.dtype), dy)
        dz_base = torch.where(papel == r, torch.as_tensor(z_, dtype=u.dtype), dz_base)
    build = papel == 2
    largura = torch.where(build, 0.90 + 0.20 * u, largura)
    alvos = []
    for p, (spread0, y0, z0, _) in enumerate(PRIORS):
        dz = torch.where(build, (0.25 if p in SOBEM_NO_BUILD else 0.10) * u, dz_base)
        alvos.append(torch.stack([spread0 * largura * (0.55 + 0.9 * a), y0 + dy - 0.3 * (a - 0.5), (z0 + dz) * (0.4 + 1.2 * h)], dim=-1))
    return torch.stack(alvos, dim=1).clamp(-1, 1)


def l_arc(saida, entrada, condicao, mascara):
    """As médias de cada seção perto das metas do papel e dos controles; z subindo no build dos sintes e do fx; e o movimento lateral que
    `movimento` pede (o `L_smooth` segura o excesso)."""
    pertenca, contagem = _secoes(entrada, mascara)  # [B, T, S], [B, S]
    alvos = alvos_do_arco(entrada, condicao)  # [B, 6, T, 3]
    previstos = torch.stack([saida[..., 1], saida[..., 2], saida[..., 3]], dim=-1)

    def por_secao(v):  # [B, 6, T, k] → [B, 6, S, k]
        return torch.einsum("bptk,bts->bpsk", v, pertenca) / (contagem[:, None, :, None] + EPS)

    peso = (contagem > 0).float()[:, None, :, None]
    medias = F.smooth_l1_loss(por_secao(previstos), por_secao(alvos), beta=0.05, reduction="none") * peso
    arco = medias.sum() / (peso.sum() * 3 + EPS)

    papel = entrada[:, 0, :, 18:24].argmax(-1)
    dentro = mascara[:, 1:] * mascara[:, :-1] * (entrada[:, 0, 1:, 17] < 0.5).float()  # o par (t-1, t) na mesma seção
    build = dentro * (papel[:, 1:] == 2).float()
    z = saida[..., 3]
    subida = sum(_media(F.relu(z[:, p, :-1] - z[:, p, 1:] + 0.002), build) for p in SOBEM_NO_BUILD) / len(SOBEM_NO_BUILD)

    drop = (papel == 3).float()
    pedido = (0.02 + 0.06 * condicao[..., 1]) * (1 + 0.5 * drop)  # |Δx_centro| médio por batida
    passo = (saida[:, :, 1:, 0] - saida[:, :, :-1, 0]).abs().mean(1)  # [B, T-1]
    movimento = _media(F.relu(pedido[:, 1:] - passo) ** 2, dentro) * 25
    return arco + subida + movimento


def l_smooth(obj, entrada, condicao, mascara):
    """Velocidade e jerk das 12 trajetórias dentro da seção, pesados por (1,25 − movimento)."""
    abre = (entrada[:, 0, :, 17] >= 0.5).float()
    peso = (1.25 - condicao[..., 1]) * mascara  # [B, T]
    v = ((obj[:, :, 1:] - obj[:, :, :-1]) ** 2).sum(-1).mean(1)  # [B, T-1]
    mv = peso[:, 1:] * mascara[:, :-1] * (1 - abre[:, 1:])
    j = ((obj[:, :, 2:] - 2 * obj[:, :, 1:-1] + obj[:, :, :-2]) ** 2).sum(-1).mean(1)  # [B, T-2], centrado em t = 1..T-2
    mj = peso[:, 1:-1] * mascara[:, :-2] * mascara[:, 2:] * (1 - abre[:, 1:-1]) * (1 - abre[:, 2:])
    return _media(v, mv) + 0.5 * _media(j, mj)


def l_prior(saida, mascara):
    """Huber da distância até a faixa saudável de cada papel (zero dentro dela)."""
    total, termos = saida.new_zeros(()), 0
    for p, faixas in enumerate(FAIXAS):
        for k, faixa in enumerate(faixas):
            if faixa is None:
                continue
            v = saida[:, p, :, 1 + k]
            fora = F.relu(faixa[0] - v) + F.relu(v - faixa[1])
            total = total + _media(F.smooth_l1_loss(fora, torch.zeros_like(fora), beta=0.1, reduction="none"), mascara)
            termos += 1
    return total / termos


def l_sup(obj, alvo, validos, mascara):
    """Huber entre os 12 objetos previstos e os do ADM editado (`alvo` [B, 12, T, 4], `validos` [B, 12])."""
    peso = validos[:, :, None] * mascara[:, None, :]
    v = F.smooth_l1_loss(obj, alvo, beta=0.05, reduction="none").mean(-1)
    return (v * peso).sum() / (peso.sum() + EPS)


def total(saida, entrada, condicao, mascara, alvo=None, validos=None, pesos=PESOS):
    """A soma ponderada e cada termo (destacado, para o registro)."""
    obj = objetos(saida)
    termos = {"unmask": l_unmask(obj, entrada, mascara), "balance": l_balance(obj, entrada, mascara),
              "gravity": l_gravity(saida, entrada, condicao, mascara), "arc": l_arc(saida, entrada, condicao, mascara),
              "smooth": l_smooth(obj, entrada, condicao, mascara), "prior": l_prior(saida, mascara)}
    if alvo is not None:
        termos["sup"] = l_sup(obj, alvo, validos, mascara)
    soma = sum(pesos[k] * v for k, v in termos.items())
    return soma, {k: float(v.detach()) for k, v in termos.items()}
