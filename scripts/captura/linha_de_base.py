"""Tarefa 2.9: linhas de base de desempenho e de qualidade.

Versionado: `linha-de-base-python.json` com tempo e pico de memória da separação, da análise e do render da música
sintética e de uma música real. Cada medição roda num processo novo sob `/usr/bin/time -l`.

Local, em `.stems/referencias/qualidade/`:
* as saídas dos scripts da triagem de 28/11 rodados de novo a partir da cópia da tarefa 1.1 (`rodada-captura/`),
  comparadas com as saídas originais;
* `remix.wav`, `plano.json` e `arranjo.mid` dos jobs `5be1a1ff214444f2` e `e1358f4eed6c4985`, com hash.

A separação precisa dos pesos do htdemucs no cache do torch (a captura não usa a rede): sem eles, a medição fica
registrada como pendente e este grupo pode rodar de novo depois da tarefa 2.10.
"""
from __future__ import annotations

import json
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path

from . import base, planos

GRUPO = "linha_de_base"
DESCRICAO = "tempo e memória do Python; triagem de 28/11 refeita; remix.wav, plano.json e arranjo.mid dos jobs"

RAIZ = base.RAIZ
JOBS = {"guess": "5be1a1ff214444f2", "hot-sexy": "e1358f4eed6c4985"}
# Argumentos que a triagem usou, reconstruídos das saídas (rótulo, seção inicial, nº de compassos, selecao do render curto).
M6 = {"guess": (31, 12), "hot-sexy": (11, 16)}
M7 = {"guess": "build_1,drop_1", "hot-sexy": "breque_1,drop_2"}


def _filho(acao: str, *args: str, timeout: int = 3600) -> dict:
    codigo = ("import sys; sys.path[:0] = [%r, %r]; from captura import base, medir_filho; base.instalar_protecoes(); "
              "medir_filho.main(sys.argv[1:])") % (str(RAIZ / "scripts"), str(RAIZ))
    ambiente = {**os.environ, "HF_HUB_OFFLINE": "1"}  # pesos só do cache local: a captura não usa a rede
    r = subprocess.run(["/usr/bin/time", "-l", sys.executable, "-c", codigo, acao, *args], capture_output=True, text=True, cwd=RAIZ,
                       timeout=timeout, env=ambiente)
    if r.returncode != 0:
        return {"erro": (r.stderr or r.stdout).strip().splitlines()[-1] if (r.stderr or r.stdout).strip() else f"código {r.returncode}"}
    medidas = json.loads(r.stdout.strip().splitlines()[-1])
    rss = re.search(r"(\d+)\s+maximum resident set size", r.stderr)
    footprint = re.search(r"(\d+)\s+peak memory footprint", r.stderr)
    medidas.update(rss_max_bytes=int(rss.group(1)) if rss else None, phys_footprint_pico_bytes=int(footprint.group(1)) if footprint else None)
    return medidas


def _pesos_do_htdemucs() -> list[str]:
    """O demucs 4.1.0 desta instalação carrega os pesos do cache do HuggingFace (safetensors) e do torch hub (.th legado)."""
    caches = (Path.home() / ".cache" / "huggingface" / "hub" / "models--adefossez--HTDemucs" / "snapshots",
              Path.home() / ".cache" / "torch" / "hub" / "checkpoints")
    return sorted(str(p) for cache in caches if cache.is_dir() for p in cache.rglob("*") if p.suffix in (".safetensors", ".th"))


def _desempenho(ctx: base.Contexto) -> None:
    pasta = ctx.musica_sintetica()
    stems = pasta / "stems"
    escritos = ctx.scratch / "baseline"
    escritos.mkdir(exist_ok=True)
    arq_analise = ctx.versionado / "analise/sintetica-completa/analise.json"
    from remixer.dominio import Analise

    analise = Analise.de_dict(json.loads(arq_analise.read_text(encoding="utf-8")))
    de_teste = planos.planos_de_teste(analise)
    plano_sintetico = escritos / "plano.json"
    plano_sintetico.write_text(json.dumps(de_teste["completo_house"]), encoding="utf-8")
    medicoes: dict[str, dict] = {}
    print("  analise da música sintética")
    medicoes["analise_sintetica"] = _filho("analise", str(pasta / "musica_teste.wav"), str(stems / "vocals.wav"), str(stems / "bass.wav"), str(stems / "other.wav"))
    print("  render da música sintética (completo_house, 24 compassos)")
    medicoes["render_sintetica_completo_house_24_compassos"] = _filho("render", str(arq_analise), str(plano_sintetico), str(stems))
    pesos = _pesos_do_htdemucs()
    if pesos:
        print("  separacao da música sintética")
        medicoes["separacao_sintetica"] = _filho("separar", str(pasta / "musica_teste.wav"))
    else:
        medicoes["separacao_sintetica"] = {"pendente": "pesos do htdemucs ausentes de ~/.cache/torch/hub/checkpoints; a captura não usa a rede. Rodar de novo depois da tarefa 2.10."}
    for musica in ctx.musicas_reais():
        if musica.chave != "guess" or musica.pasta_stems is None:
            continue
        arq = ctx.local / musica.chave / "analise" / "analise.json"
        plano_job = RAIZ / ".stems" / "gui" / "jobs" / JOBS[musica.chave] / "plano.json"
        print("  analise da música real (Guess)")
        medicoes["analise_real_guess"] = _filho("analise", str(musica.mp3), str(musica.pasta_stems / "vocals.wav"), str(musica.pasta_stems / "bass.wav"),
                                                str(musica.pasta_stems / "other.wav"))
        print("  render da música real (Guess, plano do job de 27/11, 84 compassos)")
        medicoes["render_real_guess_84_compassos"] = _filho("render", str(arq), str(plano_job), str(musica.pasta_stems))
        if pesos:
            print("  separacao da música real (Guess)")
            medicoes["separacao_real_guess"] = _filho("separar", str(musica.mp3))
        else:
            medicoes["separacao_real_guess"] = medicoes["separacao_sintetica"]
    ctx.json("linha-de-base-python.json", {
        "descricao": "Tempo e pico de memória do Python (uma execução de cada, informativo, sem asserção).",
        "maquina": {"plataforma": platform.platform(), "processador": platform.processor(), "python": platform.python_version()},
        "como_mede": "processo novo por medição sob /usr/bin/time -l: maximum resident set size e peak memory footprint, em bytes",
        "pesos_do_htdemucs_no_cache": pesos, "medicoes": medicoes,
    }, origem="captura/linha_de_base.py", tolerancia="informativo", indentar=True)


def _triagem_de_novo(ctx: base.Contexto) -> None:
    copia = ctx.local / "qualidade" / "triagem-2026-11-28"
    destino = ctx.local / "qualidade" / "rodada-captura"
    if not copia.is_dir():
        ctx.avisar("A cópia da triagem (tarefa 1.1) não existe; triagem não refeita.")
        return
    shutil.rmtree(destino, ignore_errors=True)
    destino.mkdir(parents=True)
    trabalho = ctx.scratch / "triagem"
    trabalho.mkdir()
    for script in copia.glob("m*.py"):  # a saída fixa em /tmp/kiro-triagem passa a ser a pasta desta rodada
        (trabalho / script.name).write_text(script.read_text(encoding="utf-8").replace("/tmp/kiro-triagem", str(destino)), encoding="utf-8")

    def rodar(script: str, *args: str, saida_texto: str | None = None) -> str:
        codigo = ("import sys, runpy; sys.path[:0] = [%r, %r]; from captura import base; base.instalar_protecoes(); "
                  "sys.argv = sys.argv[1:]; runpy.run_path(sys.argv[0], run_name='__main__')") % (str(RAIZ / "scripts"), str(RAIZ))
        r = subprocess.run([sys.executable, "-c", codigo, str(trabalho / script), *args], capture_output=True, text=True, cwd=RAIZ)
        if saida_texto:
            (destino / saida_texto).write_text(r.stdout, encoding="utf-8")
            (destino / saida_texto.replace("stdout", "stderr")).write_text(r.stderr, encoding="utf-8")
        if r.returncode:
            ctx.avisar(f"{script} {' '.join(args[:1])}: código {r.returncode}: {r.stderr.strip().splitlines()[-1:]}")
        return r.stdout

    print("  triagem: m1 (remix.wav dos dois jobs)")
    rodar("m1_remixes.py", saida_texto="m1_stdout.txt")
    for musica in ctx.musicas_reais():
        if musica.chave not in JOBS or musica.pasta_stems is None:
            continue
        rot = "guess" if musica.chave == "guess" else "hot"
        analise = ctx.local / musica.chave / "analise" / "analise.json"
        plano = RAIZ / ".stems" / "gui" / "jobs" / JOBS[musica.chave] / "plano.json"
        wav = RAIZ / ".stems" / "gui" / "jobs" / JOBS[musica.chave] / "remix.wav"
        print(f"  triagem: m2, m2b, m3, m4, m6 e m7 de {musica.titulo}")
        rodar("m2_grade_tom.py", str(analise), str(musica.pasta_stems), rot, saida_texto=f"m2{rot[0]}_out.txt")
        rodar("m2b_alinhamento.py", str(analise), str(musica.pasta_stems), rot)
        rodar("m3_analise.py", str(musica.mp3), str(musica.pasta_stems), rot, saida_texto=f"m3_{rot}_stdout.txt")
        rodar("m4_choque.py", str(analise), str(plano), str(musica.pasta_stems), rot)
        rodar("m6_esticamento.py", str(analise), str(musica.pasta_stems / "vocals.wav"), str(M6[musica.chave][0]), str(M6[musica.chave][1]), "120.0", rot)
        rodar("m7_render_curto.py", str(analise), str(plano), str(musica.pasta_stems), M7[musica.chave], str(wav), rot)

    # Compara cada JSON refeito com o original da triagem (ignora campos de tempo).
    comparacao: dict[str, dict] = {}
    for novo in sorted(destino.glob("*.json")):
        original = copia / novo.name
        if not original.is_file():
            comparacao[novo.name] = {"sem_original": True}
            continue
        a, b = json.loads(original.read_text(encoding="utf-8")), json.loads(novo.read_text(encoding="utf-8"))
        for d in (a, b):
            if isinstance(d, dict):
                for campo in ("_segundos", "segundos_render", "segundos"):
                    d.pop(campo, None)
        comparacao[novo.name] = {"igual_ao_original": a == b}
    ctx.json("qualidade/rodada-captura/comparacao_com_a_triagem_original.json", {
        "argumentos_reconstruidos_das_saidas": {"m6": M6, "m7": M7, "m6_bpm_novo": 120.0},
        "campos_de_tempo_ignorados": ["_segundos", "segundos_render", "segundos"], "arquivos": comparacao,
    }, versionado=False, origem="captura/linha_de_base.py: rodada de novo dos scripts da triagem", tolerancia="informativo", indentar=True)
    for arquivo in destino.rglob("*"):
        if arquivo.is_file() and arquivo.name != "comparacao_com_a_triagem_original.json":
            ctx.registrar_existente(arquivo, origem="saída de script da triagem rodado de novo (captura/linha_de_base.py)", tolerancia="informativo",
                                    versionado=False)
    print(f"  triagem refeita: {sum(1 for v in comparacao.values() if v.get('igual_ao_original'))} de {len(comparacao)} JSON iguais ao original")


def _jobs(ctx: base.Contexto) -> None:
    for chave, job in JOBS.items():
        origem = RAIZ / ".stems" / "gui" / "jobs" / job
        destino = ctx.local / "qualidade" / "jobs" / job
        destino.mkdir(parents=True, exist_ok=True)
        for nome in ("remix.wav", "plano.json", "arranjo.mid"):
            shutil.copy2(origem / nome, destino / nome)
            ctx.registrar_existente(destino / nome, origem=f".stems/gui/jobs/{job}/{nome} (job de 27/11, música {chave})", tolerancia="informativo",
                                    versionado=False, extra={"sha256_confere_com_a_origem": base.sha256_arquivo(destino / nome) == base.sha256_arquivo(origem / nome)})


def rodar(ctx: base.Contexto) -> None:
    if not ctx.reais:
        ctx.avisar("sem músicas reais: linha de base de qualidade pulada")
    else:
        _jobs(ctx)
        _triagem_de_novo(ctx)
    _desempenho(ctx)
