"""Captura as referências do Python para a porta nativa (Fase 1 da spec app-nativo-macos).

Roda com a `.venv` atual, não lê o `.env`, não chama `tem_chave_gemini()` e falha se algo tentar abrir
conexão de rede. Cada grupo mora em `scripts/captura/<grupo>.py` e expõe `rodar(ctx)`.

    .venv/bin/python scripts/capturar_referencias.py                  # todos os grupos
    .venv/bin/python scripts/capturar_referencias.py --grupos musica  # só um grupo (o manifesto é mesclado)
    .venv/bin/python scripts/capturar_referencias.py --duas-rodadas   # roda duas vezes e registra as diferenças

Destinos: `macos/RemixStudio/Tests/Referencias/` (versionado, até 2 MB por arquivo e 25 MB no total, sem WAV
nem MP3) e `.stems/referencias/<musica>/` (local, tudo o que vem de músicas reais).
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
import traceback
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RAIZ / "scripts"))
sys.path.insert(0, str(RAIZ))

# Ordem de execução. A tarefa que cria cada módulo está na spec (2.2 a 2.9).
GRUPOS = ("musica", "analise", "chops", "dsp", "pcg_sintese", "render", "planejamento", "linha_de_base", "reamostragem", "stft", "json_python")


def _argumentos(argv: list[str] | None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--grupos", help=f"lista separada por vírgulas; padrão: todos ({', '.join(GRUPOS)})")
    p.add_argument("--destino", type=Path, help="pasta das fixtures versionadas (padrão: macos/RemixStudio/Tests/Referencias)")
    p.add_argument("--local", type=Path, help="pasta das referências locais (padrão: .stems/referencias)")
    p.add_argument("--rodada", default="a", help="rótulo da rodada, só informativo")
    p.add_argument("--sem-reais", action="store_true", help="não usa as músicas reais de .stems (só a sintética)")
    p.add_argument("--continuar", action="store_true", help="um grupo que falha não interrompe os outros")
    p.add_argument("--listar", action="store_true", help="mostra os grupos e sai")
    p.add_argument("--duas-rodadas", action="store_true",
                   help="roda a captura duas vezes (a segunda numa pasta temporária) e grava as diferenças no manifesto")
    p.add_argument("--verificar", action="store_true", help="confere manifesto e disco (SHA-256, arquivos órfãos, grupos) e sai")
    p.add_argument("--comparar", nargs=2, metavar=("VERSIONADO_B", "LOCAL_B"), type=Path,
                   help="compara a rodada gravada nos destinos com a de outra pasta e grava 'nao_determinismo'")
    return p.parse_args(argv)


def _carregar_manifesto(pasta: Path, nome: str) -> dict:
    caminho = pasta / nome
    return json.loads(caminho.read_text(encoding="utf-8")) if caminho.is_file() else {}


def comparar_rodadas(versionado_a: Path, local_a: Path, versionado_b: Path, local_b: Path) -> dict:
    """Arquivos cujo SHA-256 difere entre as duas rodadas, ou que existem só numa delas."""
    diferencas: dict[str, dict] = {}
    for rotulo, pasta_a, pasta_b, nome in (("versionado", versionado_a, versionado_b, "manifesto.json"),
                                           ("local", local_a, local_b, "manifesto-local.json")):
        manifesto_b = _carregar_manifesto(pasta_b, nome)
        grupos_de_b = set(manifesto_b.get("grupos_rodados", []))  # só compara o que as duas rodadas geraram
        a = {k: v for k, v in _carregar_manifesto(pasta_a, nome).get("arquivos", {}).items() if v.get("grupo") in grupos_de_b}
        b = manifesto_b.get("arquivos", {})
        for arquivo in sorted(set(a) | set(b)):
            sha_a = a.get(arquivo, {}).get("sha256")
            sha_b = b.get(arquivo, {}).get("sha256")
            if sha_a != sha_b:
                diferencas[f"{rotulo}:{arquivo}"] = {"rodada_a": sha_a, "rodada_b": sha_b}
    return diferencas


def _gravar_nao_determinismo(versionado: Path, local: Path, diferencas: dict) -> None:
    for pasta, nome in ((versionado, "manifesto.json"), (local, "manifesto-local.json")):
        manifesto = _carregar_manifesto(pasta, nome)
        if not manifesto:
            continue
        manifesto["nao_determinismo"] = {
            "descricao": "Arquivos que mudaram entre duas execuções do script no mesmo ambiente. "
                         "Deixam de ser comparados com tolerância zero.",
            "arquivos": {k: v for k, v in diferencas.items() if k.startswith("versionado:" if pasta == versionado else "local:")},
        }
        (pasta / nome).write_text(json.dumps(manifesto, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def verificar(versionado: Path, local: Path) -> list[str]:
    """Manifesto e disco concordam? Devolve a lista de problemas (vazia = tudo certo)."""
    import hashlib

    problemas: list[str] = []
    for pasta, nome, ignorar in ((versionado, "manifesto.json", {"manifesto.json"}), (local, "manifesto-local.json", set())):
        manifesto = _carregar_manifesto(pasta, nome)
        arquivos = manifesto.get("arquivos", {})
        if not arquivos:
            problemas.append(f"{nome}: sem arquivos")
            continue
        for relativo, entrada in arquivos.items():
            caminho = pasta / relativo
            if not caminho.is_file():
                problemas.append(f"{nome}: {relativo} está no manifesto e não existe")
                continue
            h = hashlib.sha256()
            with caminho.open("rb") as f:
                for bloco in iter(lambda: f.read(1 << 20), b""):
                    h.update(bloco)
            if h.hexdigest() != entrada["sha256"]:
                problemas.append(f"{nome}: SHA-256 de {relativo} difere do manifesto")
        if pasta == versionado:
            no_disco = {p.relative_to(pasta).as_posix() for p in pasta.rglob("*") if p.is_file()} - ignorar
            problemas += [f"{nome}: {r} existe e não está no manifesto" for r in sorted(no_disco - set(arquivos))]
    grupos = set(_carregar_manifesto(versionado, "manifesto.json").get("grupos_rodados", []))
    problemas += [f"grupo {g} não consta em grupos_rodados" for g in GRUPOS if g not in grupos]
    return problemas


def _rodar(args: argparse.Namespace) -> int:
    from captura import base

    base.instalar_protecoes()  # antes de importar o remixer
    import remixer  # noqa: F401

    base.proibir_chave_gemini()
    versionado = (args.destino or base.DESTINO_VERSIONADO).resolve()
    local = (args.local or base.DESTINO_LOCAL).resolve()
    grupos = [g.strip() for g in args.grupos.split(",")] if args.grupos else list(GRUPOS)
    desconhecidos = [g for g in grupos if g not in GRUPOS]
    if desconhecidos:
        print(f"Grupo desconhecido: {', '.join(desconhecidos)}. Grupos: {', '.join(GRUPOS)}", file=sys.stderr)
        return 2

    ctx = base.Contexto(versionado, local, rodada=args.rodada, reais=not args.sem_reais)
    versionado.mkdir(parents=True, exist_ok=True)
    # Mescla com o manifesto anterior: os grupos que não rodam agora mantêm as entradas cujos arquivos ainda existem.
    for nome, pasta, chave_local in (("manifesto.json", versionado, False), ("manifesto-local.json", local, True)):
        for arquivo, entrada in _carregar_manifesto(pasta, nome).get("arquivos", {}).items():
            if entrada.get("grupo") in grupos:
                # Saída do grupo que vai rodar de novo: sai agora, para não sobrar arquivo órfão se o grupo mudou.
                (pasta / arquivo).unlink(missing_ok=True)
                continue
            if not (pasta / arquivo).exists():
                continue
            ctx.registro[("local:" if chave_local else "") + arquivo] = entrada

    rodados: list[str] = list(_carregar_manifesto(versionado, "manifesto.json").get("grupos_rodados", []))
    falhas = 0
    for nome in grupos:
        modulo = base.importar_grupo(nome)
        if modulo is None:
            print(f"[{nome}] ainda sem módulo em scripts/captura/{nome}.py; pulado")
            continue
        ctx.grupo_atual = nome
        print(f"[{nome}] {getattr(modulo, 'DESCRICAO', '')}")
        try:
            modulo.rodar(ctx)
        except Exception:  # noqa: BLE001 - o grupo inteiro é a unidade de falha
            falhas += 1
            traceback.print_exc()
            if not args.continuar:
                return 1
            continue
        if nome not in rodados:
            rodados.append(nome)
    base.escrever_manifesto(ctx, grupos_rodados=[g for g in GRUPOS if g in rodados],
                            nao_determinismo=_carregar_manifesto(versionado, "manifesto.json").get("nao_determinismo"))
    orcamento = ctx.conferir_orcamento()
    print(f"Orçamento das fixtures versionadas: {orcamento['total_bytes'] / 1e6:.2f} MB de "
          f"{orcamento['limite_total'] / 1e6:.0f} MB; maior arquivo {orcamento['maior_arquivo']} "
          f"({orcamento['maior_bytes'] / 1e6:.2f} MB de {orcamento['limite_arquivo'] / 1e6:.0f} MB)")
    return 1 if falhas else 0


def main(argv: list[str] | None = None) -> int:
    args = _argumentos(argv)
    if args.listar:
        print("\n".join(GRUPOS))
        return 0

    from captura import base  # só stdlib e numpy: não precisa das proteções para comparar manifestos

    versionado = (args.destino or base.DESTINO_VERSIONADO).resolve()
    local = (args.local or base.DESTINO_LOCAL).resolve()
    if args.verificar:
        problemas = verificar(versionado, local)
        print("\n".join(problemas) if problemas else "manifesto e disco concordam")
        return 1 if problemas else 0

    if args.comparar:
        diferencas = comparar_rodadas(versionado, local, args.comparar[0].resolve(), args.comparar[1].resolve())
        _gravar_nao_determinismo(versionado, local, diferencas)
        print(f"{len(diferencas)} arquivo(s) diferem entre as duas rodadas")
        for chave in diferencas:
            print(f"  {chave}")
        return 0

    if args.duas_rodadas:
        comum = [sys.executable, str(Path(__file__).resolve())]
        if args.grupos:
            comum += ["--grupos", args.grupos]
        if args.sem_reais:
            comum.append("--sem-reais")
        with tempfile.TemporaryDirectory(prefix="captura-b-") as tmp:
            b_versionado, b_local = Path(tmp) / "versionado", Path(tmp) / "local"
            for rotulo, destinos in (("a", []), ("b", ["--destino", str(b_versionado), "--local", str(b_local)])):
                extra_a = ["--destino", str(versionado), "--local", str(local)] if rotulo == "a" else []
                print(f"== rodada {rotulo} ==", flush=True)
                if subprocess.run([*comum, "--rodada", rotulo, *destinos, *extra_a]).returncode:
                    return 1
            return subprocess.run([*comum[:2], "--destino", str(versionado), "--local", str(local),
                                   "--comparar", str(b_versionado), str(b_local)]).returncode

    return _rodar(args)


if __name__ == "__main__":
    sys.exit(main())
