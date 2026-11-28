"""Vocal chop: uma melodia nova tocada com sílabas da voz original.

1. Na seção-fonte, acha os ataques da voz e recorta cada sílaba (80–300 ms).
2. Mede a nota de cada uma com pYIN e fica só com as afinadas e estáveis (o "a" sustentado de
   uma palavra, não um "t" ou uma respiração).
3. Para tocar um grau da escala, afina a sílaba até a nota pedida (Rubber Band, preservando os
   formantes para não virar voz de esquilo) e aplica um envelope curto.
"""
from __future__ import annotations

from dataclasses import dataclass

import librosa
import numpy as np
import pedalboard as pb
from scipy.signal import butter, sosfiltfilt

from .dominio import Analise, Secao

SR_ANALISE = 22050
ESCALAS = {"maior": (0, 2, 4, 5, 7, 9, 11), "menor": (0, 2, 3, 5, 7, 8, 10)}


@dataclass(frozen=True)
class Silaba:
    inicio: int  # amostras no stem do vocal
    fim: int
    midi: float  # nota medida (mediana do pYIN)
    instabilidade: float  # desvio da afinação, em semitons
    nivel_db: float


class BancoDeSilabas:
    def __init__(self, vocal: np.ndarray, sr: int, analise: Analise):
        self._vocal = vocal
        self._sr = sr
        self._analise = analise
        self._por_fonte: dict[str, list[Silaba]] = {}
        self._cache: dict[tuple, np.ndarray] = {}
        self.tonalidade = analise.tonalidade  # o render troca pelo "tom" do plano, se houver

    def silabas(self, fonte: Secao, quantas: int = 5) -> list[Silaba]:
        if fonte.id not in self._por_fonte:
            self._por_fonte[fonte.id] = self._extrair(fonte)
        return self._por_fonte[fonte.id][:quantas]

    def nota_base(self, silabas: list[Silaba]) -> int:
        """Tônica na oitava em que o meio da escala fica perto da voz: assim os ajustes são pequenos."""
        mediana = float(np.median([s.midi for s in silabas]))
        tonica = self.tonalidade.tonica
        return int(tonica + 12 * round((mediana - 6 - tonica) / 12))

    def alvo(self, base: int, grau: int) -> int:
        escala = ESCALAS[self.tonalidade.modo]
        return base + escala[(grau - 1) % 7] + 12 * ((grau - 1) // 7)

    def tocar(self, silaba: Silaba, alvo_midi: int, duracao: int, transpor: int = 0) -> np.ndarray:
        if duracao <= 0:
            return np.zeros((2, 0), np.float32)
        ajuste = float(np.clip(alvo_midi + transpor - silaba.midi, -12, 12))
        chave = (silaba, round(ajuste, 2), duracao)
        if chave not in self._cache:
            trecho = self._vocal[:, silaba.inicio : silaba.inicio + min(silaba.fim - silaba.inicio, duracao)]
            if trecho.shape[1] < 16:
                self._cache[chave] = np.zeros((2, duracao), np.float32)
                return self._cache[chave]
            # só a voz: o que está abaixo da fundamental é vazamento da separação, e subiria junto na afinação
            corte = min(0.75 * librosa.midi_to_hz(silaba.midi), self._sr * 0.45)
            trecho = sosfiltfilt(butter(4, corte, "highpass", fs=self._sr, output="sos"), trecho, axis=1).astype(np.float32)
            afinado = pb.time_stretch(np.ascontiguousarray(trecho), self._sr, stretch_factor=1.0,
                                      pitch_shift_in_semitones=ajuste, preserve_formants=True)
            saida = np.zeros((2, duracao), np.float32)
            n = min(afinado.shape[1], duracao)
            saida[:, :n] = afinado[:, :n]
            ataque = min(int(0.004 * self._sr), n // 2)
            soltura = min(int(0.03 * self._sr), n // 3)
            if ataque > 0:
                saida[:, :ataque] *= np.linspace(0, 1, ataque, dtype=np.float32)
            if soltura > 0:
                saida[:, n - soltura : n] *= np.linspace(1, 0, soltura, dtype=np.float32)
            self._cache[chave] = saida
        return self._cache[chave]

    def _extrair(self, fonte: Secao) -> list[Silaba]:
        inicios = self._analise.inicios_compasso
        a = max(0, min(int(inicios[fonte.compasso_inicio] * self._sr), self._vocal.shape[1]))
        b = max(a, min(int(inicios[fonte.compasso_inicio + fonte.compassos] * self._sr), self._vocal.shape[1]))
        if b - a < int(0.08 * self._sr):
            return []
        mono = librosa.resample(self._vocal[:, a:b].mean(axis=0), orig_sr=self._sr, target_sr=SR_ANALISE)
        if len(mono) == 0 or float(np.max(np.abs(mono))) < 1e-6:
            return []
        envelope = librosa.onset.onset_strength(y=mono, sr=SR_ANALISE, hop_length=256)
        picos = librosa.onset.onset_detect(onset_envelope=envelope, sr=SR_ANALISE, hop_length=256)
        if len(picos) == 0:
            return []
        ataques = librosa.frames_to_samples(librosa.onset.onset_backtrack(picos, envelope), hop_length=256)
        referencia = np.percentile(np.abs(mono), 99) + 1e-9

        # pYIN em passagem única na seção inteira: muito mais rápido e preserva continuidade do HMM
        hop_pyin = 128
        f0_secao, sonoro_secao, _ = librosa.pyin(
            mono, fmin=70, fmax=900, sr=SR_ANALISE, frame_length=1024, hop_length=hop_pyin
        )

        candidatas = []
        for inicio, proximo in zip(ataques, list(ataques[1:]) + [len(mono)]):
            duracao = min(proximo - inicio, int(0.3 * SR_ANALISE))
            if duracao < int(0.08 * SR_ANALISE):
                continue
            f_ini = librosa.samples_to_frames(inicio, hop_length=hop_pyin)
            f_fim = max(f_ini + 1, librosa.samples_to_frames(inicio + duracao, hop_length=hop_pyin))
            f0 = f0_secao[f_ini:f_fim]
            sonoro = sonoro_secao[f_ini:f_fim]
            if len(sonoro) == 0:
                continue
            validas = sonoro & np.isfinite(f0)
            if np.mean(validas) < 0.6:
                continue  # consoante, ruído ou respiração
            trecho = mono[inicio : inicio + duracao]
            notas = librosa.hz_to_midi(f0[validas])
            instabilidade = float(np.std(notas))
            if instabilidade > 0.6:
                continue  # escorregando entre notas: afinar soaria errado
            medido = float(np.median(f0[validas]))
            notas = notas + 12 * np.log2(fundamental(trecho, SR_ANALISE, medido) / medido)  # corrige erro de oitava
            nivel = 20 * np.log10(np.sqrt(np.mean(trecho ** 2)) / referencia + 1e-9)
            escala = self._sr / SR_ANALISE
            candidatas.append(Silaba(
                inicio=a + int(inicio * escala),
                fim=a + int((inicio + duracao) * escala),
                midi=float(np.median(notas)),
                instabilidade=instabilidade,
                nivel_db=float(nivel),
            ))
        # as mais altas e mais firmes primeiro
        return sorted(candidatas, key=lambda s: s.nivel_db - 8 * s.instabilidade, reverse=True)


def fundamental(trecho: np.ndarray, sr: int, f0: float) -> float:
    """Corrige erros de oitava do detector: entre f0/2, f0 e 2·f0, a fundamental é a mais grave cuja
    série harmônica de verdade aparece no espectro.

    Uma fundamental real tem energia nos seus múltiplos ímpares (f, 3f, 5f, 7f), não só nos pares.
    Assim, um 2º harmônico forte (voz masculina) não passa por fundamental, e um vazamento grave da
    separação uma oitava abaixo também não.
    """
    espectro = np.abs(np.fft.rfft(trecho * np.hanning(len(trecho)), 16384))
    freqs = np.fft.rfftfreq(16384, 1 / sr)
    nyquist = sr * 0.48

    def amplitude(f: float) -> float:
        tol = min(f * 0.03, 25.0)  # evita janelas largas demais nos harmônicos agudos
        return float(espectro[(freqs > f - tol) & (freqs < f + tol)].max(initial=0.0))

    for candidato in (f0 / 2, f0, f0 * 2):
        if not 60 < candidato < 1500:
            continue
        imp_f = [candidato * k for k in (1, 3, 5, 7) if candidato * k < nyquist]
        par_f = [candidato * k for k in (2, 4, 6, 8) if candidato * k < nyquist]
        if not imp_f or not par_f:
            continue
        impares = np.mean([amplitude(f) for f in imp_f])
        pares = np.mean([amplitude(f) for f in par_f])
        if impares > 0.25 * pares:
            return candidato
    return f0
