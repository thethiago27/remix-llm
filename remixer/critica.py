"""Crítica objetiva pós-render: mede o remix pronto para diagnóstico e revisão pelo LLM.

O LLM não ouve o áudio; este módulo traduz o áudio renderizado em números interpretáveis
(LUFS por seção, relação vocal/base, vocal exposto sem base, choques harmônicos e pico real).
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np
import pyloudnorm as pyln

from .dominio import Analise, Plano, SecaoDoPlano
from .render import ESCALAS, ResultadoRender, _ciclo, _Grade
from .sintese import SR


@dataclass(frozen=True)
class MetricaSecao:
    nome: str
    compassos: int
    inicio_s: float
    fim_s: float
    lufs_mix: float | None
    lufs_vocal: float | None
    lufs_base: float | None
    diferenca_vocal_base_lu: float | None
    vocal_exposto_frac: float


@dataclass(frozen=True)
class RelatorioCritica:
    lufs_integrado: float | None
    lufs_alvo: float
    pico_dbfs: float
    secoes: tuple[MetricaSecao, ...]
    problemas: tuple[str, ...]

    @property
    def ok(self) -> bool:
        return not self.problemas

    def para_dict(self) -> dict:
        return {
            "lufs_integrado": _arredondar(self.lufs_integrado),
            "lufs_alvo": round(self.lufs_alvo, 1),
            "pico_dbfs": round(self.pico_dbfs, 2),
            "secoes": [
                {
                    "nome": s.nome,
                    "compassos": s.compassos,
                    "inicio_s": round(s.inicio_s, 1),
                    "fim_s": round(s.fim_s, 1),
                    "lufs_mix": _arredondar(s.lufs_mix),
                    "lufs_vocal": _arredondar(s.lufs_vocal),
                    "lufs_base": _arredondar(s.lufs_base),
                    "diferenca_vocal_base_lu": _arredondar(s.diferenca_vocal_base_lu),
                    "vocal_exposto_frac": round(s.vocal_exposto_frac, 2),
                }
                for s in self.secoes
            ],
            "problemas": list(self.problemas),
        }

    def resumo_texto(self) -> str:
        lufs_str = f"{self.lufs_integrado:.1f}" if self.lufs_integrado is not None else "-inf"
        linhas = [
            f"Relatório pós-render: {lufs_str} LUFS (alvo {self.lufs_alvo:.1f}) · pico {self.pico_dbfs:.2f} dBFS"
        ]
        for s in self.secoes:
            lm = f"{s.lufs_mix:5.1f}" if s.lufs_mix is not None else "  -  "
            diff = f"{s.diferenca_vocal_base_lu:+5.1f} LU" if s.diferenca_vocal_base_lu is not None else "    -   "
            linhas.append(
                f"  {s.nome:<10} {s.inicio_s:5.1f}–{s.fim_s:5.1f}s  mix {lm} LUFS  "
                f"voz/base {diff}  exposto {s.vocal_exposto_frac:4.0%}"
            )
        if self.problemas:
            linhas.append("  Pontos de atenção:")
            for p in self.problemas:
                linhas.append(f"  - {p}")
        else:
            linhas.append("  Nenhum problema relevante detectado.")
        return "\n".join(linhas)


def analisar_render(resultado: ResultadoRender, plano: Plano, analise: Analise, sr: int = SR) -> RelatorioCritica:
    """Mede loudness, balanço vocal/base, exposição da voz e choques harmônicos no remix."""
    grade = _Grade(plano.bpm, sr, plano.swing)
    audio = resultado.audio
    fim = min(resultado.fim_musical, audio.shape[1])
    medidor = pyln.Meter(sr)

    lufs_global = _medir_lufs(medidor, audio[:, :fim], sr)
    pico = float(np.max(np.abs(audio))) if audio.size else 0.0
    pico_dbfs = 20.0 * np.log10(max(pico, 1e-9))

    vocal_bus = resultado.buses.get("vocal")
    base_bus = _somar_buses_instrumentais(resultado.buses, audio.shape[1])

    metricas: list[MetricaSecao] = []
    problemas: list[str] = []
    inicio = 0
    for idx, secao in enumerate(plano.secoes, start=1):
        a = grade.amostra(inicio)
        b = min(grade.amostra(inicio + secao.compassos), audio.shape[1])
        lufs_mix = _medir_lufs(medidor, audio[:, a:b], sr)
        lufs_v = _medir_lufs(medidor, vocal_bus[:, a:b], sr) if vocal_bus is not None and secao.vocal != "nenhum" else None
        lufs_b = _medir_lufs(medidor, base_bus[:, a:b], sr) if base_bus is not None else None
        diff = (lufs_v - lufs_b) if (lufs_v is not None and lufs_b is not None) else None
        exposto = _fracao_vocal_exposto(vocal_bus[:, a:b], base_bus[:, a:b], sr) if (
            vocal_bus is not None and base_bus is not None and secao.vocal != "nenhum"
        ) else 0.0

        metricas.append(MetricaSecao(
            nome=secao.nome,
            compassos=secao.compassos,
            inicio_s=a / sr,
            fim_s=b / sr,
            lufs_mix=lufs_mix,
            lufs_vocal=lufs_v,
            lufs_base=lufs_b,
            diferenca_vocal_base_lu=diff,
            vocal_exposto_frac=exposto,
        ))

        if diff is not None and diff < -5.5:
            problemas.append(
                f"Seção {idx} ({secao.nome}): vocal está muito abaixo da base ({diff:+.1f} LU); alivie camadas nessa seção."
            )
        elif diff is not None and diff > 6.5:
            problemas.append(
                f"Seção {idx} ({secao.nome}): vocal está muito acima da base ({diff:+.1f} LU); adicione base ou harmonia."
            )
        if exposto > 0.35 and "reverb_no_vocal" not in secao.fx:
            problemas.append(
                f"Seção {idx} ({secao.nome}): vocal fica exposto sem base em {exposto:.0%} do trecho; "
                "adicione harmonia_original, sintes ou reverb_no_vocal."
            )
        choque = _checar_choque_harmonico(secao, plano, analise)
        if choque:
            problemas.append(f"Seção {idx} ({secao.nome}): {choque}")
        inicio += secao.compassos

    # Dinâmica entre drops e breaks/versos
    lufs_drops = [m.lufs_mix for m in metricas if "drop" in m.nome.lower() and m.lufs_mix is not None]
    lufs_breaks = [m.lufs_mix for m in metricas if any(k in m.nome.lower() for k in ("break", "respiro", "ponte")) and m.lufs_mix is not None]
    if lufs_drops and lufs_breaks and min(lufs_drops) <= max(lufs_breaks) + 0.5:
        problemas.append(
            f"Dinâmica fraca: o drop ({min(lufs_drops):.1f} LUFS) não está mais forte que o break ({max(lufs_breaks):.1f} LUFS)."
        )

    if lufs_global is not None and abs(lufs_global - resultado.lufs_alvo) > 2.5:
        problemas.append(
            f"Loudness integrado ({lufs_global:.1f} LUFS) ficou distante do alvo ({resultado.lufs_alvo:.1f} LUFS)."
        )

    return RelatorioCritica(
        lufs_integrado=lufs_global,
        lufs_alvo=resultado.lufs_alvo,
        pico_dbfs=pico_dbfs,
        secoes=tuple(metricas),
        problemas=tuple(problemas),
    )


def _medir_lufs(medidor: pyln.Meter, audio: np.ndarray, sr: int) -> float | None:
    if audio.shape[1] < int(0.45 * sr):  # bloco mínimo do BS.1770 = 400 ms
        return None
    valor = float(medidor.integrated_loudness(audio.T))
    return valor if np.isfinite(valor) else None


def _somar_buses_instrumentais(buses: dict[str, np.ndarray], n: int) -> np.ndarray | None:
    inst = [b for nome, b in buses.items() if nome != "vocal"]
    if not inst:
        return np.zeros((2, n), np.float32)
    soma = np.zeros((2, n), np.float32)
    for b in inst:
        m = min(b.shape[1], n)
        soma[:, :m] += b[:, :m]
    return soma


def _fracao_vocal_exposto(vocal: np.ndarray, base: np.ndarray, sr: int) -> float:
    """Fração dos blocos de 100 ms com voz ativa onde a base fica mais de 20 dB abaixo."""
    hop = max(1, int(0.1 * sr))
    n = min(vocal.shape[1], base.shape[1]) // hop
    if n == 0:
        return 0.0
    v_rms = np.sqrt((vocal.mean(axis=0)[: n * hop].reshape(n, hop) ** 2).mean(axis=1))
    b_rms = np.sqrt((base.mean(axis=0)[: n * hop].reshape(n, hop) ** 2).mean(axis=1))
    pico_v = float(np.percentile(v_rms, 95))
    if pico_v < 1e-4:
        return 0.0
    ativos = v_rms > pico_v * 0.12
    if not np.any(ativos):
        return 0.0
    expostos = ativos & (b_rms < v_rms * 0.1)  # base > 20 dB abaixo da voz
    return float(np.sum(expostos) / np.sum(ativos))


def _checar_choque_harmonico(secao: SecaoDoPlano, plano: Plano, analise: Analise) -> str | None:
    """Detecta se melodias ou chops caem repetidamente meio tom acima de uma nota do acorde da fonte."""
    if not secao.fonte or not analise.acordes:
        return None
    fonte = analise.secao(secao.fonte)
    if fonte is None:
        return None
    tom = plano.tom or analise.tonalidade
    escala = ESCALAS[tom.modo]
    ciclo = _ciclo(secao, fonte.compassos)

    notas_acorde: set[int] = set()
    for k in range(min(secao.compassos, ciclo)):
        origem = fonte.compasso_inicio + k % ciclo
        if origem < len(analise.acordes) and analise.acordes[origem][0] >= 0:
            tonica, qual = analise.acordes[origem]
            intervalos = (0, 7) if qual == "5" else (0, 4, 7) if qual == "maior" else (0, 3, 7)
            for iv in intervalos:
                notas_acorde.add((tonica + iv) % 12)
    if not notas_acorde:
        return None

    graus_melodicos: list[int] = []
    if secao.chops and secao.chops.padrao:
        graus_melodicos.extend(secao.chops.graus)
    for sinte in secao.sintes:
        if sinte.papel == "melodia" and sinte.graus:
            graus_melodicos.extend(sinte.graus)
    if not graus_melodicos:
        return None

    classes = [(tom.tonica + escala[(g - 1) % 7]) % 12 for g in graus_melodicos]
    # nota fora do conjunto de notas dos acordes e a 1 semitom acima de alguma nota do acorde (b9)
    choques = [c for c in classes if c not in notas_acorde and (c - 1) % 12 in notas_acorde]
    if len(choques) / len(classes) >= 0.4:
        return (
            f"{len(choques)}/{len(classes)} notas de melodia/chops caem meio tom acima de notas dos acordes da fonte; "
            "ajuste o campo 'tom' ou use a pentatônica."
        )
    return None


def _arredondar(valor: float | None) -> float | None:
    return round(valor, 1) if valor is not None else None
