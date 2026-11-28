"""Processo filho das medições de desempenho (tarefa 2.9): roda uma ação e imprime o tempo em JSON na última linha.

O pai mede o pico de memória do processo inteiro com `/usr/bin/time -l`, por isso cada medição roda num processo novo.
"""
from __future__ import annotations

import json
import sys
import tempfile
import time
from pathlib import Path


def main(argv: list[str]) -> None:
    acao, args = argv[0], argv[1:]
    t0 = time.perf_counter()
    marcas: dict[str, float] = {}
    if acao == "analise":
        from remixer import analise as A

        mix, vocal, baixo, harmonia = (Path(a) if a != "-" else None for a in args)
        marcas["inicio_s"] = time.perf_counter() - t0
        resultado = A.analisar(mix, vocal, baixo, harmonia)
        saida = {"bpm": resultado.bpm, "compassos": len(resultado.inicios_compasso) - 1}
    elif acao == "render":
        from remixer.dominio import Analise, Plano
        from remixer.render import SR, Renderizador
        from remixer.separacao import Stems

        analise = Analise.de_dict(json.loads(Path(args[0]).read_text(encoding="utf-8")))
        plano = Plano.de_dict(json.loads(Path(args[1]).read_text(encoding="utf-8")))
        stems = Stems(Path(args[2]))
        audio = {"vocal": stems.carregar("vocals", SR)}
        if stems.tem("drums"):
            audio["bateria"] = stems.carregar("drums", SR)
        if any(s.harmonia_original for s in plano.secoes):
            audio["harmonia"] = stems.carregar_harmonia(SR)
        marcas["carregar_stems_s"] = time.perf_counter() - t0
        t1 = time.perf_counter()
        resultado = Renderizador(analise, audio).renderizar_com_buses(plano)
        marcas["renderizar_s"] = time.perf_counter() - t1
        saida = {"amostras": int(resultado.audio.shape[1]), "compassos": plano.total_compassos}
    elif acao == "separar":
        from remixer.separacao import SeparadorDemucs

        with tempfile.TemporaryDirectory(prefix="separacao-") as cache:
            stems = SeparadorDemucs(Path(cache)).separar(Path(args[0]))
            saida = {"stems": sorted(stems.disponiveis())}
    else:
        raise SystemExit(f"ação desconhecida: {acao}")
    marcas["total_s"] = time.perf_counter() - t0
    print(json.dumps({"acao": acao, **saida, **marcas}))


if __name__ == "__main__":
    main(sys.argv[1:])
