"""Copia as entradas da triagem e da Propriedade 35 para dentro de `.stems/referencias/qualidade/entradas-2026-11-30/` (achado Q3 da R5b).

Antes, os testes liam os stems do Demucs de `.stems/htdemucs/`, os MP3 de `.stems/gui/sessoes/` e a análise de Guess de `.stems/analises/`:
pastas fora de `.stems/referencias/`, que a cópia de segurança da 27.4 não lista. A cópia fica ao lado das outras da linha de base, com o
`manifesto.json` (SHA-256 de cada arquivo) no mesmo formato do de `sem-sirene-2026-11-29/`. Só lê as origens; não apaga nem muda nada fora do destino.

Uso: .venv/bin/python scripts/captura/copiar_entradas_da_triagem.py
"""

import hashlib
import json
import shutil
from datetime import date
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
STEMS = RAIZ / ".stems"
DESTINO = STEMS / "referencias" / "qualidade" / "entradas-2026-11-30"
MUSICAS = ["guess", "hot-sexy", "danceteria", "im-your-girl-right"]
PASTAS_DOS_STEMS = ["Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05", "Hot___Sexy_-_Zara_Larsson_47fb2952"]
ANALISE_DE_GUESS = "Guess_featuring_billie_eilish_-_Charli_XCX_5395980f4329.json"


def sha256(caminho: Path) -> str:
    h = hashlib.sha256()
    with caminho.open("rb") as f:
        for bloco in iter(lambda: f.read(1 << 20), b""):
            h.update(bloco)
    return h.hexdigest()


def mp3_da_musica(chave: str) -> tuple[Path, str]:
    """O MP3 das sessões da GUI cujo SHA-256 é o que a captura decodificou (`decodificacao.json`)."""
    info = json.loads((STEMS / "referencias" / chave / "decodificacao.json").read_text(encoding="utf-8"))
    for candidato in (STEMS / "gui" / "sessoes").glob(f"*/{info['arquivo']}"):
        if sha256(candidato) == info["sha256_mp3"]:
            return candidato, info["arquivo"]
    raise SystemExit(f"MP3 de {chave} não achado em .stems/gui/sessoes com o SHA-256 {info['sha256_mp3']}")


def main() -> None:
    copias: dict[str, Path] = {}
    for pasta in PASTAS_DOS_STEMS:
        for nome in ["bass", "drums", "other", "vocals"]:
            copias[f"htdemucs/{pasta}/{nome}.wav"] = STEMS / "htdemucs" / pasta / f"{nome}.wav"
    copias[f"analises/{ANALISE_DE_GUESS}"] = STEMS / "analises" / ANALISE_DE_GUESS
    for chave in MUSICAS:
        origem, arquivo = mp3_da_musica(chave)
        copias[f"mp3/{arquivo}"] = origem

    arquivos = {}
    for relativo, origem in copias.items():
        destino = DESTINO / relativo
        destino.parent.mkdir(parents=True, exist_ok=True)
        if not destino.exists():
            shutil.copyfile(origem, destino)
        arquivos[relativo] = {"sha256": sha256(destino), "bytes": destino.stat().st_size, "origem_sha256": sha256(origem)}
        if arquivos[relativo]["sha256"] != arquivos[relativo]["origem_sha256"]:
            raise SystemExit(f"{relativo}: a cópia difere da origem")
        del arquivos[relativo]["origem_sha256"]

    manifesto = {
        "descricao": "Entradas da Propriedade 35 e da triagem (tarefas 30.4, 30.5 e 32): stems do Demucs do Python de Guess e Hot & Sexy, a análise do cache do "
                     "Python de Guess e os 4 MP3 das músicas da linha de base. Copiados de .stems/htdemucs, .stems/analises e .stems/gui/sessoes, que a cópia de "
                     "segurança da 27.4 não lista. Os testes leem só daqui.",
        "copiado_em": date.today().isoformat(),
        "origem": ".stems/htdemucs/, .stems/analises/ e .stems/gui/sessoes/",
        "gerado_por": "scripts/captura/copiar_entradas_da_triagem.py (R5b, achado Q3)",
        "arquivos": arquivos,
    }
    (DESTINO / "manifesto.json").write_text(json.dumps(manifesto, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"{len(arquivos)} arquivos em {DESTINO}")


if __name__ == "__main__":
    main()
