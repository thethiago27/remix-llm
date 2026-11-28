"""Análise da música mixada: grade de compassos, tom, seções, energia e presença de vocal.

Usa só librosa para ficar fácil de instalar. Para produção, o allin1 (estrutura + downbeats)
e o Essentia (KeyExtractor) são mais precisos; basta devolver a mesma Analise.
"""
from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from string import ascii_uppercase

import librosa
import numpy as np
from scipy.signal import find_peaks

from .dominio import Analise, Secao, Tonalidade

SR_ANALISE = 22050
VERSAO_CACHE_ANALISE = 2

# Perfis de Krumhansl-Kessler: quanto cada grau "pertence" a uma tonalidade maior/menor
PERFIL_MAIOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
PERFIL_MENOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
FRASE = 4  # compassos por frase; seções sempre começam numa frase
MARGEM_DA_TERCA = 0.03  # abaixo disso, maior e menor empatam e o acorde vira "5" (sem terça)
VARIACAO_MAXIMA_ANDAMENTO = 0.01  # desvio mediano de 1% no BPM local = andamento oscilando (ao vivo)


class AnaliseError(ValueError):
    """Erro de análise musical (ex.: áudio silencioso ou curto demais)."""


def _assinatura_analise(*caminhos: Path | None) -> str:
    h = hashlib.sha256(f"v{VERSAO_CACHE_ANALISE}".encode())
    for caminho in caminhos:
        if caminho is None or not caminho.is_file():
            h.update(b"<none>")
            continue
        stat = caminho.stat()
        h.update(f"{caminho.name}:{stat.st_size}:".encode())
        with caminho.open("rb") as f:
            h.update(f.read(65536))
            if stat.st_size > 65536:
                f.seek(max(0, stat.st_size - 65536))
                h.update(f.read(65536))
    return h.hexdigest()[:12]


def analisar_com_cache(
    pasta_cache: Path,
    caminho_mix: Path,
    caminho_vocal: Path | None = None,
    caminho_base: Path | None = None,
    caminho_harmonia: Path | None = None,
) -> tuple[Analise, bool]:
    """Lê a análise do cache em disco se os arquivos não mudaram; senão analisa e salva."""
    chave = _assinatura_analise(caminho_mix, caminho_vocal, caminho_base, caminho_harmonia)
    pasta = pasta_cache / "analises"
    arquivo = pasta / f"{caminho_mix.stem}_{chave}.json"
    if arquivo.is_file():
        try:
            return Analise.de_dict(json.loads(arquivo.read_text())), True
        except (ValueError, KeyError, TypeError):
            pass  # cache corrompido/antigo: recalcula

    resultado = analisar(caminho_mix, caminho_vocal, caminho_base, caminho_harmonia)
    pasta.mkdir(parents=True, exist_ok=True)
    temporario = pasta / f".{arquivo.name}.tmp"
    temporario.write_text(json.dumps(resultado.para_dict(), ensure_ascii=False))
    temporario.replace(arquivo)
    return resultado, False


def analisar(caminho_mix: Path, caminho_vocal: Path | None = None, caminho_base: Path | None = None,
             caminho_harmonia: Path | None = None) -> Analise:
    """caminho_base: stem com o baixo da original (bass.wav do Demucs ou instrumental.wav), para a nota
    do baixo em cada compasso. caminho_harmonia: stem sem voz nem bateria (other.wav ou instrumental.wav),
    para o acorde de cada compasso. Sem eles, usa o mix."""
    y, sr = librosa.load(caminho_mix, sr=SR_ANALISE, mono=True)
    duracao = len(y) / sr
    if duracao < 1.0 or float(np.max(np.abs(y))) < 1e-6:
        raise AnaliseError("Áudio silencioso ou curto demais para analisar.")

    # Cache local de HPSS: no UVR (base == harmonia == instrumental.wav), evita carregar e rodar HPSS 2x
    harmonicos: dict[Path | None, np.ndarray] = {}

    def _harmonico(caminho: Path | None) -> np.ndarray:
        chave = caminho.resolve() if caminho is not None else None
        if chave not in harmonicos:
            sinal = librosa.load(caminho, sr=sr, mono=True)[0] if caminho is not None else y
            harmonicos[chave] = librosa.effects.harmonic(sinal, margin=3.0)
        return harmonicos[chave]

    beats, bpm_compasso = _batidas(y, sr)
    inicios, bpm = _grade_de_compassos(y, sr, beats, duracao, bpm_compasso)
    features = _features_por_compasso(y, sr, inicios)
    energia_db = _rms_db_por_compasso(y, sr, inicios)
    vocal = _presenca_vocal(caminho_vocal, inicios) if caminho_vocal else np.zeros(len(inicios) - 1)

    limites, limiar, frases = _segmentar(features, energia_db, vocal)
    harm_base = _harmonico(caminho_base)
    harm_acordes = _harmonico(caminho_harmonia or caminho_base)
    if caminho_harmonia is not None and caminho_base is not None and caminho_harmonia.resolve() != caminho_base.resolve():
        n_min = min(len(harm_acordes), len(harm_base))
        sinal_tom = harm_acordes[:n_min] + harm_base[:n_min]
    else:
        sinal_tom = harm_acordes

    notas_baixo = _notas_do_baixo(harm_base, sr, inicios)
    acordes = _acordes(harm_acordes, sr, inicios, notas_baixo)
    return Analise(
        bpm=bpm,
        tonalidade=_estimar_tonalidade(sinal_tom, sr),
        inicios_compasso=inicios,
        secoes=_montar_secoes(limites, limiar, frases, energia_db, vocal),
        duracao=duracao,
        notas_baixo=notas_baixo,
        acordes=acordes,
    )


def _agregar_por_compasso(matriz: np.ndarray, frames: np.ndarray) -> np.ndarray:
    """Média de cada linha da matriz dentro de cada compasso [frames[k], frames[k+1]).

    Garante exatamente len(frames) - 1 colunas, sem perder o 1º nem o último compasso quando
    frames[0] == 0 ou frames[-1] >= matriz.shape[1] (caso em que librosa.util.sync deduplica).
    """
    n_frames = matriz.shape[1]
    colunas = []
    for a, b in zip(frames[:-1], frames[1:]):
        a_i = int(np.clip(a, 0, max(n_frames - 1, 0)))
        b_i = int(np.clip(b, a_i + 1, n_frames))
        if b_i > a_i and n_frames > 0:
            colunas.append(matriz[:, a_i:b_i].mean(axis=1))
        else:
            colunas.append(np.zeros(matriz.shape[0], dtype=matriz.dtype))
    return np.stack(colunas, axis=1) if colunas else np.zeros((matriz.shape[0], 0), dtype=matriz.dtype)


def _acordes(fonte_harmonica: np.ndarray, sr: int, inicios, notas_baixo) -> tuple[tuple[int, str], ...]:
    """Acorde de cada compasso: o croma (sem percussão) comparado com as 24 tríades maiores e menores.

    A nota do baixo desempata (Lá menor e Dó maior dividem duas notas; quem está no baixo decide).
    Devolve (tônica, "maior" | "menor" | "5"), ou (-1, "") num compasso sem harmonia; "5" quando a
    terça é ambígua, para quem for tocar por cima não arriscar a terça errada.
    """
    croma = librosa.feature.chroma_cqt(y=fonte_harmonica, sr=sr, fmin=librosa.note_to_hz("C2"), n_octaves=5)
    frames = librosa.time_to_frames(inicios, sr=sr)
    por_compasso = _agregar_por_compasso(croma, frames)

    modelos = []
    for tonica in range(12):
        for qualidade, intervalos in (("maior", (0, 4, 7)), ("menor", (0, 3, 7))):
            v = np.zeros(12)
            v[[(tonica + i) % 12 for i in intervalos]] = 1.0
            v[tonica] = 1.2  # a tônica pesa um pouco mais que terça e quinta
            modelos.append((tonica, qualidade, v / np.linalg.norm(v)))

    energia = por_compasso.sum(axis=0)
    limiar_energia = 0.1 * np.percentile(energia, 85) if len(energia) else 0.0
    acordes = []
    for k, c in enumerate(por_compasso.T):
        if energia[k] < limiar_energia:
            acordes.append((-1, ""))
            continue
        c = c / (np.linalg.norm(c) + 1e-9)
        baixo = notas_baixo[k] if k < len(notas_baixo) else -1
        nota = {(m[0], m[1]): float(c @ m[2]) + (0.08 if m[0] == baixo else 0.0) for m in modelos}
        tonica, qualidade = max(nota, key=nota.get)
        outra = "menor" if qualidade == "maior" else "maior"
        if nota[(tonica, qualidade)] - nota[(tonica, outra)] < MARGEM_DA_TERCA:
            qualidade = "5"  # terça ambígua (power chord, guitarra distorcida): só tônica e quinta
        acordes.append((tonica, qualidade))
    return tuple(acordes)


def _notas_do_baixo(base_harmonica: np.ndarray, sr: int, inicios) -> tuple[int, ...]:
    """Nota mais presente nas 3 oitavas graves (Mi1–Ré#4), compasso a compasso.

    Recebe áudio já sem percussão (HPSS) e usa fmin=E1 com 24 bins/oitava para ter resolução
    temporal melhor entre compassos vizinhos. -1 quando não há grave no compasso.
    """
    croma = librosa.feature.chroma_cqt(y=base_harmonica, sr=sr, fmin=librosa.note_to_hz("E1"), n_octaves=3,
                                       bins_per_octave=24, norm=None)
    frames = librosa.time_to_frames(inicios, sr=sr)
    por_compasso = _agregar_por_compasso(croma, frames)
    energia = por_compasso.sum(axis=0)
    limiar = 0.1 * np.percentile(energia, 85) if len(energia) else 0.0
    presente = energia > limiar
    return tuple(int(np.argmax(c)) if ok else -1 for c, ok in zip(por_compasso.T, presente))


def _grade_de_compassos(y, sr, beats, duracao, bpm_compasso: float | None) -> tuple[np.ndarray, float]:
    """Início de cada compasso (em segundos) e o BPM.

    Andamento constante (estúdio): grade rígida ajustada aos ataques. Não confia na fase do beat
    tracker, que vem quantizada em ~23 ms e às vezes pula meio tempo entre seções (batida ↔ contratempo).
    Andamento que oscila (ao vivo): segue as batidas detectadas, só suavizando o tamanho dos compassos.
    """
    # Ponto de partida sem quantização: o BPM do compasso ou, sem ele, a inclinação da reta das batidas
    if bpm_compasso and bpm_compasso > 0:
        periodo = 60.0 / bpm_compasso
    elif len(beats) >= 2:
        periodo = float(np.polyfit(np.arange(len(beats)), beats, 1)[0])
    else:
        raise AnaliseError("Não foi possível detectar batidas suficientes para estimar o andamento.")
    if not np.isfinite(periodo) or periodo <= 0:
        raise AnaliseError("Andamento detectado é inválido.")

    if _andamento_estavel(beats, periodo) or len(beats) < 8:
        periodo, semicolcheias = _grade_de_semicolcheias(y, sr, periodo, duracao)
        fase_um = _semicolcheia_do_um(y, sr, semicolcheias, periodo)
        downbeats = semicolcheias[fase_um::16]
    else:
        downbeats = beats[_fase_do_downbeat(y, sr, beats) :: 4]
        if len(downbeats) >= 2:
            tamanhos = np.convolve(np.pad(np.diff(downbeats), 1, mode="edge"), np.ones(3) / 3, mode="valid")
            downbeats = downbeats[0] + np.concatenate([[0.0], np.cumsum(tamanhos)])

    if len(downbeats) == 0:
        raise AnaliseError("Áudio curto demais: não foi possível formar nenhum compasso completo.")
    if len(downbeats) == 1:
        fim_unico = downbeats[0] + 4.0 * periodo
        if fim_unico <= duracao + 0.05:
            downbeats = np.append(downbeats, fim_unico)
        else:
            raise AnaliseError("Áudio curto demais: é necessário pelo menos 1 compasso completo.")
    else:
        fim = downbeats[-1] + (downbeats[-1] - downbeats[-2])
        if fim <= duracao + 0.05:
            downbeats = np.append(downbeats, fim)  # fecha o último compasso completo
    return downbeats, 60.0 / periodo


def _batidas(y, sr) -> tuple[np.ndarray, float | None]:
    """Batidas do beat tracker, no andamento certo.

    O tracker às vezes trava em 1,5× ou 2× o tempo real (ritmos pontuados, 3+3+2). O compasso é mais
    confiável: é o pico mais forte da autocorrelação dos ataques entre 1,3 e 3,2 s (75–185 BPM em 4/4).
    Se os dois discordam, o tracker roda de novo forçado no andamento do compasso.
    """
    tempo, beats = librosa.beat.beat_track(y=y, sr=sr, units="time")
    bpm_compasso = _bpm_pelo_compasso(y, sr)
    bpm_tracker = float(np.atleast_1d(tempo)[0]) if np.size(tempo) else 0.0
    if bpm_compasso and (bpm_tracker <= 0 or abs(np.log(bpm_tracker / bpm_compasso)) > 0.03):
        _, beats = librosa.beat.beat_track(y=y, sr=sr, bpm=bpm_compasso, units="time")
    return beats, bpm_compasso


def _bpm_pelo_compasso(y, sr, hop: int = 256) -> float | None:
    envelope = librosa.onset.onset_strength(y=y, sr=sr, hop_length=hop)
    centrado = envelope - envelope.mean()
    autocorrelacao = librosa.autocorrelate(centrado)
    if len(autocorrelacao) == 0 or autocorrelacao[0] <= 1e-12:
        return None
    autocorrelacao = autocorrelacao / autocorrelacao[0]
    atrasos = np.arange(len(autocorrelacao)) * hop / sr
    faixa = np.flatnonzero((atrasos >= 1.3) & (atrasos <= 3.2))
    if len(faixa) < 3:
        return None
    picos, _ = find_peaks(autocorrelacao[faixa])
    if not len(picos):
        return None
    j = faixa[picos[np.argmax(autocorrelacao[faixa][picos])]]
    pico_principal = float(autocorrelacao[j])
    a, b, c = autocorrelacao[j - 1 : j + 2]
    denom = a - 2 * b + c
    delta = float(np.clip(0.5 * (a - c) / denom, -0.5, 0.5)) if abs(denom) > 1e-12 else 0.0
    atraso = (j + delta) * hop / sr  # refino parabólico do pico
    if atraso <= 0:
        return None
    bpm = 240.0 / atraso
    # desambiguação de oitava: se o pico caiu fora de 92–152 BPM mas o dobro/metade está nessa faixa
    # com autocorrelação quase igual (>= 85%), prefere o andamento natural
    if not 92.0 <= bpm <= 152.0:
        for fator in (0.5, 2.0):
            cand_atraso = atraso * fator
            if 1.3 <= cand_atraso <= 3.2 and 92.0 <= 240.0 / cand_atraso <= 152.0:
                idx = int(round(cand_atraso * sr / hop))
                janela = autocorrelacao[max(idx - 2, 0) : min(idx + 3, len(autocorrelacao))]
                if len(janela) and float(janela.max()) >= 0.85 * pico_principal:
                    atraso = cand_atraso
                    break
    return 240.0 / atraso


def _andamento_estavel(beats, periodo: float, janela_s: float = 20.0) -> bool:
    """BPM local praticamente igual na música inteira.

    O período local é a inclinação da reta das batidas em cada janela (mais fino que a mediana dos
    intervalos, que vem quantizada). Usa o desvio mediano para a intro e o fade-out não pesarem.
    """
    if len(beats) < 2:
        return True
    locais = []
    for inicio in np.arange(beats[0], beats[-1], janela_s):
        trecho = beats[(beats >= inicio) & (beats < inicio + janela_s)]
        if len(trecho) >= 8:
            locais.append(np.polyfit(np.arange(len(trecho)), trecho, 1)[0])
    if len(locais) < 3:
        return True
    locais = np.array(locais)
    mediana = np.median(locais)
    if mediana <= 0:
        return True
    return bool(np.median(np.abs(locais - mediana)) / mediana < VARIACAO_MAXIMA_ANDAMENTO)


def _ataques(y, sr, hop: int = 64, **kwargs) -> tuple[np.ndarray, np.ndarray]:
    """Instante em que cada ataque começa (com backtrack) e a força dele."""
    envelope = librosa.onset.onset_strength(y=y, sr=sr, hop_length=hop, **kwargs)
    picos = librosa.onset.onset_detect(onset_envelope=envelope, sr=sr, hop_length=hop)
    if len(picos) == 0:
        return np.zeros(0, dtype=float), np.zeros(0, dtype=float)
    inicios = librosa.onset.onset_backtrack(picos, envelope)
    return librosa.frames_to_time(inicios, sr=sr, hop_length=hop), envelope[picos]


def _grade_de_semicolcheias(y, sr, periodo: float, duracao: float) -> tuple[float, np.ndarray]:
    """Ajusta período e fase como um pente sobre os ataques.

    O período é o que mais concentra os ataques (±1% em torno do beat tracker). A fase é tirada na
    grade de semicolcheias porque todo ataque cai nela, inclusive em ritmos sincopados.
    """
    t, forca = _ataques(y, sr)
    semi = periodo / 4
    if len(t) == 0 or float(np.sum(forca)) <= 0:
        return periodo, semi * np.arange(max(1, int(duracao / semi)))
    candidatos = periodo * (1 + np.linspace(-0.015, 0.015, 601))
    periodo = max(candidatos, key=lambda p: abs(np.sum(forca * np.exp(2j * np.pi * t / p))))

    semi = periodo / 4
    fase = (np.angle(np.sum(forca * np.exp(2j * np.pi * t / semi))) / (2 * np.pi) * semi) % semi
    desvios = t - (fase + np.round((t - fase) / semi) * semi)
    proximos = desvios[np.abs(desvios) < semi / 3]
    if len(proximos):
        fase = (fase + float(np.median(proximos))) % semi  # mediana: robusta a ataques lentos, sempre >= 0
    n_passos = max(1, int((duracao - fase) / semi))
    return periodo, fase + semi * np.arange(n_passos)


def _semicolcheia_do_um(y, sr, semicolcheias: np.ndarray, periodo: float) -> int:
    """Qual das 16 semicolcheias é o "1": onde o grave bate forte e a harmonia muda."""
    hop = 128
    graves = librosa.onset.onset_strength(y=y, sr=sr, hop_length=hop, fmax=200, n_mels=32)
    croma = librosa.feature.chroma_cqt(y=y, sr=sr, hop_length=hop)
    frames = librosa.time_to_frames(semicolcheias, sr=sr, hop_length=hop)
    frames = frames[(frames >= 0) & (frames < len(graves))]
    if len(frames) == 0:
        return 0

    janela = max(1, int(0.06 * sr / hop))  # o pico do envelope vem uns 30–40 ms depois do começo do ataque
    forca_grave = np.array([graves[f : f + janela].max() for f in frames])
    largura = max(1, int(periodo * sr / hop))
    mudanca = np.array([
        np.linalg.norm(croma[:, f : f + largura].mean(axis=1) - croma[:, f - largura : f].mean(axis=1))
        if largura <= f < croma.shape[1] - largura else np.nan
        for f in frames
    ])
    pontuacao = _zscore_nan(forca_grave) + (0.0 if np.all(np.isnan(mudanca)) else _zscore_nan(mudanca))
    medias = [
        float(np.nanmean(pontuacao[k::16])) if np.any(~np.isnan(pontuacao[k::16])) else -np.inf
        for k in range(16)
    ]
    return int(np.argmax(medias)) if any(np.isfinite(m) for m in medias) else 0


def _fase_do_downbeat(y, sr, beats) -> int:
    """Qual dos 4 tempos é o "1": onde o grave bate forte e a harmonia muda."""
    if len(beats) < 4:
        return 0
    graves = librosa.onset.onset_strength(y=y, sr=sr, fmax=200, n_mels=32)
    frames = np.clip(librosa.time_to_frames(beats, sr=sr), 0, max(len(graves) - 1, 0))
    forca_grave = np.array([graves[max(f - 2, 0) : min(f + 3, len(graves))].max() for f in frames])

    croma_bruto = librosa.feature.chroma_cqt(y=y, sr=sr)
    limites = np.concatenate([[0], frames, [croma_bruto.shape[1]]])
    por_batida = _agregar_por_compasso(croma_bruto, limites)  # len(beats) + 1 colunas
    mudanca_harmonica = np.linalg.norm(np.diff(por_batida, axis=1), axis=0)

    pontuacao = _zscore(forca_grave) + _zscore(mudanca_harmonica)
    return int(np.argmax([pontuacao[p::4].mean() for p in range(4)]))


def _estimar_tonalidade(sinal_harmonico: np.ndarray, sr: int) -> Tonalidade:
    croma = librosa.feature.chroma_cqt(y=sinal_harmonico, sr=sr).mean(axis=1)
    melhor = max(
        ((np.corrcoef(croma, np.roll(perfil, t))[0, 1], t, modo)
         for perfil, modo in ((PERFIL_MAIOR, "maior"), (PERFIL_MENOR, "menor"))
         for t in range(12)),
    )
    return Tonalidade(tonica=melhor[1], modo=melhor[2])


def _features_por_compasso(y, sr, inicios) -> np.ndarray:
    """Croma (harmonia) + MFCC (timbre) médios por compasso, normalizados."""
    frames = librosa.time_to_frames(inicios, sr=sr)
    croma = _agregar_por_compasso(librosa.feature.chroma_cqt(y=y, sr=sr), frames)
    mfcc = _agregar_por_compasso(librosa.feature.mfcc(y=y, sr=sr, n_mfcc=13), frames)
    return np.vstack([_zscore(croma, axis=1), _zscore(mfcc, axis=1)])


def _rms_db_por_compasso(y, sr, inicios) -> np.ndarray:
    amostras = np.clip((inicios * sr).astype(int), 0, len(y))
    return np.array([
        20 * np.log10(np.sqrt(np.mean(y[a:b] ** 2)) + 1e-9) if b > a else -180.0
        for a, b in zip(amostras[:-1], amostras[1:])
    ])


def _presenca_vocal(caminho_vocal: Path, inicios) -> np.ndarray:
    v, sr = librosa.load(caminho_vocal, sr=SR_ANALISE, mono=True)
    db = _rms_db_por_compasso(v, sr, inicios)
    if len(db) == 0:
        return np.zeros(0)
    limiar = max(-45.0, np.percentile(db, 95) - 20.0)
    return (db > limiar).astype(float)


@dataclass(frozen=True)
class _Frases:
    inicios: list[int]  # compasso em que cada frase começa
    matriz: np.ndarray  # uma coluna de features por frase


def _frases(features: np.ndarray, energia_db: np.ndarray, vocal: np.ndarray, deslocamento: int) -> _Frases:
    """Média por frase de 4 compassos. Assim o ciclo de acordes some e sobra o que muda entre seções.

    Com deslocamento > 0, os primeiros compassos (anacruse/intro curta) viram uma frase própria.
    Energia e vocal ganham peso extra porque são o que mais separa verso, refrão e intro.
    """
    n = features.shape[1]
    inicios = ([0] if deslocamento else []) + list(range(deslocamento, n, FRASE))
    if len(inicios) > 1 and n - inicios[-1] < FRASE // 2:
        inicios.pop()  # sobra curta no fim entra na última frase
    trechos = list(zip(inicios, inicios[1:] + [n]))
    timbre_harmonia = np.stack([features[:, a:b].mean(axis=1) for a, b in trechos], axis=1)
    energia = np.array([energia_db[a:b].mean() for a, b in trechos])
    voz = np.array([vocal[a:b].mean() for a, b in trechos])
    matriz = np.vstack([_zscore(timbre_harmonia, axis=1), 2 * _zscore(energia)[None], 2 * _zscore(voz)[None]])
    return _Frases(inicios, matriz)


def _segmentar(features, energia_db, vocal) -> tuple[list[int], float, _Frases]:
    """Fronteira onde uma frase difere muito da anterior (novidade acima de um limiar robusto).

    Testa as 4 maneiras de agrupar os compassos em frases e fica com a de fronteiras mais nítidas,
    porque muitas músicas começam com anacruse e as frases não começam no compasso 0.
    Devolve também o limiar: ele é a régua de "diferente o bastante para ser outra seção".
    """
    melhor = None
    for deslocamento in range(FRASE):
        frases = _frases(features, energia_db, vocal, deslocamento)
        if frases.matriz.shape[1] < 3:
            continue
        novidade = np.linalg.norm(np.diff(frases.matriz, axis=1), axis=0)
        mediana = np.median(novidade)
        nitidez = np.sort(novidade)[-3:].mean() / (mediana + 1e-9)
        if melhor is None or nitidez > melhor[0]:
            melhor = (nitidez, frases, novidade, float(mediana + 1.5 * np.median(np.abs(novidade - mediana))))
    if melhor is None:
        return [0], float("inf"), _frases(features, energia_db, vocal, 0)
    _, frases, novidade, limiar = melhor
    return [0] + [frases.inicios[i + 1] for i, d in enumerate(novidade) if d > limiar], limiar, frases


def _montar_secoes(limites, limiar, frases: _Frases, energia_db, vocal) -> tuple[Secao, ...]:
    n = len(energia_db)
    fins = limites[1:] + [n]
    medias_db = np.array([energia_db[a:b].mean() for a, b in zip(limites, fins)])
    faixa = np.ptp(medias_db) or 1.0
    energia = (medias_db - medias_db.min()) / faixa
    inicios_frase = np.array(frases.inicios)

    prototipos: list[np.ndarray] = []
    secoes = []
    for i, (a, b) in enumerate(zip(limites, fins)):
        colunas = (inicios_frase >= a) & (inicios_frase < b)
        media = frases.matriz[:, colunas].mean(axis=1)
        rotulo = _rotular(media, prototipos, limiar)
        secoes.append(Secao(
            id=f"S{i + 1}",
            rotulo=rotulo,
            compasso_inicio=a,
            compassos=b - a,
            energia=round(float(energia[i]), 2),
            vocal=round(float(vocal[a:b].mean()), 2),
        ))
    return tuple(secoes)


def _letra_rotulo(indice: int) -> str:
    """0→A, 25→Z, 26→AA, 27→AB... (evita IndexError em músicas muito longas)."""
    letras = []
    n = indice
    while True:
        letras.append(ascii_uppercase[n % 26])
        n = n // 26 - 1
        if n < 0:
            break
    return "".join(reversed(letras))


def _rotular(media: np.ndarray, prototipos: list[np.ndarray], limiar: float) -> str:
    """Mesma letra se, colocadas lado a lado, as duas seções não formariam uma fronteira."""
    distancias = [np.linalg.norm(media - p) for p in prototipos]
    if distancias and min(distancias) <= limiar:
        return _letra_rotulo(int(np.argmin(distancias)))
    prototipos.append(media)
    return _letra_rotulo(len(prototipos) - 1)


def _zscore(x: np.ndarray, axis: int = -1) -> np.ndarray:
    return (x - x.mean(axis=axis, keepdims=True)) / (x.std(axis=axis, keepdims=True) + 1e-9)


def _zscore_nan(x: np.ndarray) -> np.ndarray:
    return (x - np.nanmean(x)) / (np.nanstd(x) + 1e-9)
