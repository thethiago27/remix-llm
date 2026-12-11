"""O `--adm-ref` do treino (tarefa 48.5, design de 10/12/2026, seção 5.3, perda `L_sup`): lê os renders do RemixStudio em que o usuário editou
o palco no Logic Pro e devolve, para cada um, as entradas da rede (do sidecar `atmos_features.bin`) e as 12 trajetórias de destino,
amostradas do `<axml>` do ADM BWF nas batidas exatas do sidecar.

Uma pasta de render tem o `atmos_features.bin` e o ADM: `*_editado.wav` (o reexportado pelo usuário) ou, sem ele, o `atmos_adm.wav`. Os
objetos se casam pelos nomes fixos ("Drums Air L", …, "FX R"); os mudos no `atmos.json` (ou com o bus em silêncio no sidecar) ficam de
fora da perda. A posição de uma batida é a do fim dela, pela semântica do ADM: o bloco anda da posição do anterior até a dele em
`interpolationLength` (ou na duração inteira, sem `jumpPosition`) e fica parado no resto.

`--conferir <pasta>` lê um master gerado pelo app com o palco determinístico, refaz o palco e a guarda em Python (fallback.py) a partir do
sidecar e compara com as trajetórias lidas do ADM: o leitor, o sidecar e o fallback de uma vez.

    REMIX_ESPACIAL_COPIAR_PARA=/tmp/master swift test --filter fallbackGracioso      (em macos/RemixStudio)
    tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/adm_ref.py --conferir /tmp/master

Licença MIT.
"""

import argparse
import json
import math
import struct
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import numpy as np

AQUI = Path(__file__).resolve().parent
sys.path.insert(0, str(AQUI))

from contrato_espacial import NOMES_DOS_OBJETOS, N_PARES, SLOT_DA_VOZ, ler_sidecar  # noqa: E402

FOLGA = 5e-4


def _chunks(arquivo):
    """Os chunks de um RIFF, RF64 ou BW64 lidos em fluxo (o tamanho do `data` maior que 4 GB vem do `ds64`).

    O `data` nunca entra na memória: é pulado com seek, então um ADM de ~1 GB custa só os cabeçalhos e o `<axml>` (~100 KB),
    venha ele antes ou depois do `data`. Os demais chunks são devolvidos com o conteúdo."""
    cabeca = arquivo.read(12)
    if len(cabeca) < 12 or cabeca[:4] not in (b"RIFF", b"RF64", b"BW64") or cabeca[8:12] != b"WAVE":
        raise ValueError("não é um WAV/RF64")
    tamanho_do_data = None
    while True:
        cab = arquivo.read(8)
        if len(cab) < 8:
            return
        nome, tamanho = cab[:4], struct.unpack("<I", cab[4:])[0]
        if nome == b"data" and tamanho == 0xFFFFFFFF and tamanho_do_data is not None:
            tamanho = tamanho_do_data
        if nome == b"data":
            arquivo.seek(tamanho + (tamanho & 1), 1)  # SEEK_CUR: o áudio não é lido
            yield nome, b""
            continue
        conteudo = arquivo.read(tamanho)
        if tamanho & 1:
            arquivo.seek(1, 1)  # o byte de padding dos chunks ímpares
        if nome == b"ds64" and len(conteudo) >= 16:
            tamanho_do_data = struct.unpack_from("<Q", conteudo, 8)[0]
        yield nome, conteudo


def _sem_namespace(elemento):
    for e in elemento.iter():
        if isinstance(e.tag, str) and "}" in e.tag:
            e.tag = e.tag.split("}", 1)[1]
    return elemento


def _tempo(texto):
    """`HH:MM:SS.fffff` (com qualquer número de casas), `HH:MM:SS.zzzzzS48000` (amostras na taxa dada) ou `S.fffff` (o
    `interpolationLength`), em segundos."""
    partes = texto.strip().split(":")
    segundos = 0.0
    for p in partes[:-1]:
        segundos = segundos * 60 + float(p)
    ultimo = partes[-1]
    if "S" in ultimo:
        inteiro, _, resto = ultimo.partition(".")
        amostras, _, taxa = resto.partition("S")
        return segundos * 60 + int(inteiro) + int(amostras) / int(taxa)
    return segundos * 60 + float(ultimo)


def ler_axml(caminho):
    """O `<axml>` de um ADM BWF: para cada `audioObjectName`, a lista de blocos (início, duração, posição [x, y, z, size], interpolação)."""
    with open(caminho, "rb") as arquivo:  # em fluxo: o `data` de ~1 GB é pulado com seek, sem entrar na memória
        texto = next((c for n, c in _chunks(arquivo) if n == b"axml"), None)
    if texto is None:
        raise ValueError(f"{caminho} sem chunk axml")
    raiz = _sem_namespace(ET.fromstring(texto.rstrip(b"\x00")))
    pacotes = {p.get("audioPackFormatID"): [r.text.strip() for r in p.findall("audioChannelFormatIDRef")] for p in raiz.iter("audioPackFormat")}
    canais = {c.get("audioChannelFormatID"): c for c in raiz.iter("audioChannelFormat")}
    objetos = {}
    for o in raiz.iter("audioObject"):
        nome = o.get("audioObjectName")
        refs = [r.text.strip() for r in o.findall("audioPackFormatIDRef")]
        blocos = []
        for pacote in refs:
            for canal_id in pacotes.get(pacote, []):
                canal = canais.get(canal_id)
                if canal is None or canal.get("typeDefinition") != "Objects":
                    continue
                for b in canal.findall("audioBlockFormat"):
                    cartesiano = (b.findtext("cartesian") or "0").strip() == "1"
                    posicao = {p.get("coordinate"): float(p.text) for p in b.findall("position")}
                    if not cartesiano or not {"X", "Y", "Z"} <= set(posicao):
                        raise ValueError(f"{caminho}: o objeto {nome} não está em coordenadas cartesianas (X, Y, Z)")
                    inicio = _tempo(b.get("rtime", "00:00:00.00000"))
                    duracao = _tempo(b.get("duration")) if b.get("duration") else None
                    salto = b.find("jumpPosition")
                    if salto is not None and (salto.text or "0").strip() == "1":
                        interpolacao = _tempo(salto.get("interpolationLength", "0"))
                    else:
                        interpolacao = duracao  # sem salto, o bloco interpola na duração inteira
                    tamanho = float(b.findtext("width") or 0.0)
                    blocos.append((inicio, duracao, (posicao["X"], posicao["Y"], posicao["Z"], tamanho), interpolacao))
        if blocos:
            objetos[nome] = sorted(blocos, key=lambda b: b[0])
    return objetos


def posicao_em(blocos, tempo, folga=FOLGA):
    """A posição renderizada no instante `tempo` (s). Cada bloco que começou antes anda da posição alcançada até a dele, por
    `interpolationLength`, até o próprio fim; `folga` (meio milissegundo, maior que os arredondamentos das amostras de 48 kHz e dos 10 µs
    do ADM) põe o bloco que começa na fronteira na batida seguinte e completa a interpolação que acaba nela."""
    posicao = np.array(blocos[0][2], dtype=np.float64)
    for k, (inicio, duracao, destino, interpolacao) in enumerate(blocos):
        if inicio >= tempo - folga:
            break
        fim = inicio + duracao if duracao else (blocos[k + 1][0] if k + 1 < len(blocos) else math.inf)
        fracao = 1.0 if not interpolacao else min(1.0, (min(tempo, fim) + folga - inicio) / interpolacao)
        posicao = posicao + (np.asarray(destino, dtype=np.float64) - posicao) * fracao
    return posicao


def trajetorias(objetos, segundos):
    """As 12 trajetórias [12, T, 4] no fim de cada batida e quais objetos existem no ADM."""
    t_total = len(segundos) - 1
    saida = np.zeros((2 * N_PARES, t_total, 4))
    achados = np.zeros(2 * N_PARES, dtype=bool)
    for o, nome in enumerate(NOMES_DOS_OBJETOS):
        if nome not in objetos:
            continue
        achados[o] = True
        for t in range(t_total):
            saida[o, t] = posicao_em(objetos[nome], segundos[t + 1])
    return saida, achados


def _adm_da_pasta(pasta):
    editados = sorted(Path(pasta).glob("*_editado.wav"))
    if editados:
        return editados[0]
    padrao = Path(pasta) / "atmos_adm.wav"
    return padrao if padrao.exists() else None


def _mudos(pasta, entrada):
    caminho = Path(pasta) / "atmos.json"
    if caminho.exists():
        nomes = set(json.loads(caminho.read_text(encoding="utf-8")).get("objetos_mudos", []))
        return np.array([n in nomes for n in NOMES_DOS_OBJETOS])
    silencio = entrada[3:, :, 8].max(axis=1) <= 0  # o bus do par em silêncio a música inteira
    return np.repeat(silencio, 2)


def carregar_render(pasta):
    """Uma amostra de treino (entrada [9, T, 24], condicao [T, 4], energia_db [9, T] aproximado, alvo [12, T, 4], validos [12]), ou None."""
    sidecar = Path(pasta) / "atmos_features.bin"
    adm = _adm_da_pasta(pasta)
    if not sidecar.exists() or adm is None:
        return None
    s = ler_sidecar(sidecar)
    entrada, condicao = s["entrada"], s["condicao"]
    alvo, achados = trajetorias(ler_axml(adm), s["segundos"])
    validos = (achados & ~_mudos(pasta, entrada)).astype(np.float32)
    energia = (60.0 * entrada[:, :, 8].astype(np.float64) - 60.0).astype(np.float32)  # o dB da feature 8 (exato entre −60 e 0 dB)
    return entrada, condicao, energia, alvo.astype(np.float32), validos


def carregar(pasta):
    """Todos os renders em `pasta` (ela mesma e as subpastas)."""
    pasta = Path(pasta)
    candidatas = [pasta] + sorted(p for p in pasta.rglob("*") if p.is_dir())
    amostras = [a for a in (carregar_render(p) for p in candidatas) if a is not None]
    if not amostras:
        raise SystemExit(f"nenhum render com atmos_features.bin e ADM em {pasta}")
    return amostras


LIMIAR_DE_FUSAO = 0.005


def fundir(trajetoria, limiar=LIMIAR_DE_FUSAO):
    """A fusão dos `BlocosDoADM`: a batida que difere menos de `limiar` (em x, y, z e size) da posição do bloco aberto fica nele."""
    saida = np.array(trajetoria, dtype=np.float64)
    bloco = saida[0].copy()
    for t in range(1, len(saida)):
        if np.abs(saida[t] - bloco).max() < limiar:
            saida[t] = bloco
        else:
            bloco = saida[t].copy()
    return saida


def conferir(pasta):
    """O palco determinístico refeito do sidecar (com a fusão dos blocos) contra o lido do ADM do app: a maior diferença nos objetos que
    tocam."""
    from contrato_espacial import objetos_da_saida
    from fallback import dirigir_fallback, guardar

    entrada, condicao, energia, alvo, validos = carregar_render(pasta)
    voz = entrada[SLOT_DA_VOZ, :, 8].astype(np.float64) * 60 - 60 > -36
    esperado = np.stack([fundir(o) for o in guardar(objetos_da_saida(dirigir_fallback(entrada, condicao)), entrada, condicao, voz)])
    diferenca = np.abs(esperado - alvo).max(axis=(1, 2))
    for o, nome in enumerate(NOMES_DOS_OBJETOS):
        print(f"  {nome:18s} {'mudo' if not validos[o] else f'maior diferença {diferenca[o]:.3g}'}")
    pior = float(diferenca[validos > 0].max())
    print(f"{int(validos.sum())} objetos que tocam, {entrada.shape[1]} batidas: maior diferença {pior:.3g}")
    return pior


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--conferir", type=Path, required=True, help="uma pasta com o master do app (atmos_adm.wav, atmos_features.bin)")
    args = p.parse_args()
    if conferir(args.conferir) > 1e-5:
        sys.exit("as trajetórias lidas do ADM não batem com o palco determinístico refeito do sidecar")


if __name__ == "__main__":
    main()
