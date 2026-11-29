"""Tarefa 25.8, regra do usuário: o lado Python da sessão ABX "remix do Python contra v1 nativo" sem o efeito "sirene".

Para cada job de 27/11 (Guess e Hot & Sexy), tira "sirene" do `fx` de todas as seções do `plano.json` do job e renderiza essa cópia
no Python com a análise do Python (`.stems/referencias/<musica>/analise/analise.json`) e os stems do Python (`.stems/htdemucs/`), pelo
mesmo caminho que reproduziu bit a bit o `remix.wav` dos jobs na captura (`Renderizador.renderizar_com_buses`, PCM_24 como a GUI).

Roda com a `.venv` atual, sem Gemini, sem rede e sem ler o `.env`:

    .venv/bin/python scripts/fase6_render_python_sem_sirene.py [pasta]

Grava em `<pasta>/<musica>/` (padrão: `~/Library/Caches/RemixStudio/audicao`): `plano_sem_sirene.json` e `python_sem_sirene.wav`.
O lado nativo (AudicaoTests.prepararAudicaoDaFase6) lê o mesmo `plano_sem_sirene.json` e confere que é a cópia que ele mesmo faria.
"""
from __future__ import annotations

import copy
import hashlib
import json
import sys
from pathlib import Path

import numpy as np
import soundfile as sf

RAIZ = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RAIZ))

from remixer import render as R  # noqa: E402
from remixer.dominio import Analise, Plano  # noqa: E402
from remixer.separacao import Stems  # noqa: E402
from remixer.validacao import validar_plano  # noqa: E402

JOBS = {"guess": ("5be1a1ff214444f2", "Guess_featuring"), "hot-sexy": ("e1358f4eed6c4985", "Hot___Sexy")}


def sem_sirene(plano: dict) -> tuple[dict, int]:
    copia = copy.deepcopy(plano)
    tiradas = 0
    for secao in copia.get("secoes", []):
        fx = secao.get("fx") or []
        tiradas += sum(1 for f in fx if f == "sirene")
        if "fx" in secao:
            secao["fx"] = [f for f in fx if f != "sirene"]
    return copia, tiradas


def main() -> None:
    destino = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / "Library/Caches/RemixStudio/audicao"
    for chave, (job, prefixo) in JOBS.items():
        plano = json.loads((RAIZ / ".stems/gui/jobs" / job / "plano.json").read_text(encoding="utf-8"))
        copia, tiradas = sem_sirene(plano)
        assert all("sirene" not in (s.get("fx") or []) for s in copia["secoes"])
        analise = Analise.de_dict(json.loads((RAIZ / ".stems/referencias" / chave / "analise/analise.json").read_text(encoding="utf-8")))
        pasta = next(p for p in sorted((RAIZ / ".stems/htdemucs").iterdir()) if p.name.startswith(prefixo))
        stems = Stems(pasta)
        validacao = validar_plano(copia, analise, stems_disponiveis=set(stems.disponiveis()))
        if not validacao.ok:
            raise SystemExit(f"{chave}: a cópia sem sirene não passa na validação: {validacao.erros}")
        p = Plano.de_dict(copia)
        audio = {"vocal": stems.carregar("vocals", R.SR)}
        if stems.tem("drums"):
            audio["bateria"] = stems.carregar("drums", R.SR)
        if any(s.harmonia_original for s in p.secoes):
            harmonia = stems.carregar_harmonia(R.SR)
            if harmonia is not None:
                audio["harmonia"] = harmonia
        resultado = R.Renderizador(analise, audio).renderizar_com_buses(p)
        saida = destino / chave
        saida.mkdir(parents=True, exist_ok=True)
        (saida / "plano_sem_sirene.json").write_text(json.dumps(copia, ensure_ascii=False, indent=2), encoding="utf-8")
        temporario = saida / ".python_sem_sirene.tmp.wav"
        sf.write(temporario, resultado.audio.T, R.SR, subtype="PCM_24")  # como a GUI grava o remix.wav
        temporario.replace(saida / "python_sem_sirene.wav")
        hash_master = hashlib.sha256(np.ascontiguousarray(resultado.audio).tobytes()).hexdigest()
        print(f"{chave}: job {job}, {tiradas} 'sirene' tiradas, {resultado.audio.shape[1] / R.SR:.1f} s, master float32 {hash_master[:12]}, "
              f"marcos {[m.nome for m in resultado.marcos]} -> {saida / 'python_sem_sirene.wav'}")


if __name__ == "__main__":
    main()
