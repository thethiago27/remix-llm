"""Base da captura de referências do Python (tarefa 2.1 da spec app-nativo-macos).

Tudo o que os grupos de `scripts/captura/` precisam em comum fica aqui:

* `Contexto`: escritores de `.npy`, `.json`, `.jsonl` e `.mid` que registram SHA-256, origem e tolerância de
  cada arquivo no manifesto e conferem o orçamento das fixtures versionadas a cada escrita;
* proteções do processo: sem rede e sem ler o `.env` (o script nunca deve precisar de nenhum dos dois);
* `interceptar`: troca uma função pelo registrador no namespace onde ela é chamada (por exemplo,
  `remixer.render.butter` e não `scipy.signal.butter`, porque o código faz `from scipy.signal import butter`).

O script roda com a `.venv` atual. Nada aqui chama `tem_chave_gemini()`.
"""
from __future__ import annotations

import builtins
import hashlib
import importlib
import importlib.metadata as metadados
import io
import json
import os
import socket
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Iterator

import numpy as np

from .desvios import DESVIOS_E_OBSERVACOES

RAIZ = Path(__file__).resolve().parents[2]
DESTINO_VERSIONADO = RAIZ / "macos" / "RemixStudio" / "Tests" / "Referencias"
DESTINO_LOCAL = RAIZ / ".stems" / "referencias"

LIMITE_ARQUIVO = 2 * 1024 * 1024  # 2 MB por arquivo versionado
LIMITE_TOTAL = 25 * 1024 * 1024  # 25 MB no total
SUFIXOS_PROIBIDOS = {".wav", ".mp3", ".flac", ".m4a", ".ogg", ".aif", ".aiff"}  # D21: nenhuma fixture versionada em áudio
DESCRITORES_NPY = {"<f4", "<f8", "<i4", "<i8", "|b1"}  # o que o leitor de `.npy` do Swift entende (tarefa 5.4)

# Tolerâncias iniciais: tabela "Tolerâncias" do design. A definitiva sai da primeira porta de cada primitiva
# (maior entre 4x o erro observado e o piso daqui) e é gravada de volta no manifesto.
TOLERANCIAS: dict[str, dict[str, Any]] = {
    "exato": {"comparacao": "igualdade exata", "meta": 0},
    "bytes": {"comparacao": "bytes iguais", "meta": 0},
    "sintese": {"comparacao": "erro absoluto máximo", "meta": 1e-6},
    "filtros": {"comparacao": "erro relativo máximo, float64", "meta": 1e-9},
    "lufs": {"comparacao": "diferença absoluta (LU)", "meta": 0.01},
    "rubberband": {"comparacao": "SNR da diferença (dB)", "meta": "medir; se não for bit a bit, 90"},
    "efeitos": {"comparacao": "SNR da diferença (dB)", "meta": 60},
    "espectral": {"comparacao": "erro relativo por quadro (STFT, mel, onset, MFCC)", "meta": 1e-4},
    "cqt": {"comparacao": "erro relativo por quadro ou cents (CQT, croma, HPSS, pYIN)", "meta": "1e-3 ou 1 cent"},
    "bpm": {"comparacao": "erro relativo", "meta": 0.001},
    "inicios_compasso": {"comparacao": "diferença absoluta", "meta": "sintética: 1 ms; reais: mediana de 2 ms"},
    "discretas": {
        "comparacao": "seções, rótulos, acordes, baixo, tom",
        "meta": "sintética: igualdade; reais: acordes e baixo iguais em 95% dos compassos, limites de seção em 90%, tom igual",
    },
    "render_lufs": {"comparacao": "diferença absoluta (LU), por seção e por bus", "meta": 0.2},
    "critica": {"comparacao": "conjunto de problemas igual", "meta": 0},
    "informativo": {"comparacao": "informativo, sem asserção", "meta": None},
}


class ErroDeCaptura(RuntimeError):
    """Violação de uma regra da captura (rede, `.env`, orçamento, formato de arquivo)."""


# --------------------------------------------------------------------------------------------------
# Proteções do processo
# --------------------------------------------------------------------------------------------------

_protegido = False


def _bloquear_rede() -> None:
    original_connect = socket.socket.connect
    original_connect_ex = socket.socket.connect_ex
    original_getaddrinfo = socket.getaddrinfo
    original_create = socket.create_connection

    def e_remoto(endereco: Any, familia: int) -> bool:
        # Unix sockets e o próprio laço local não saem da máquina; o resto é rede.
        if familia == getattr(socket, "AF_UNIX", -1):
            return False
        host = endereco[0] if isinstance(endereco, tuple) and endereco else endereco
        return host not in ("127.0.0.1", "::1", "localhost", "0.0.0.0", "")

    def connect(self: socket.socket, endereco: Any) -> Any:
        if e_remoto(endereco, self.family):
            raise ErroDeCaptura(f"A captura não pode abrir conexão de rede (connect {endereco!r}).")
        return original_connect(self, endereco)

    def connect_ex(self: socket.socket, endereco: Any) -> Any:
        if e_remoto(endereco, self.family):
            raise ErroDeCaptura(f"A captura não pode abrir conexão de rede (connect_ex {endereco!r}).")
        return original_connect_ex(self, endereco)

    def getaddrinfo(host: Any, *args: Any, **kwargs: Any) -> Any:
        if host not in (None, "127.0.0.1", "::1", "localhost", ""):
            raise ErroDeCaptura(f"A captura não pode resolver nomes de rede (getaddrinfo {host!r}).")
        return original_getaddrinfo(host, *args, **kwargs)

    def create_connection(endereco: Any, *args: Any, **kwargs: Any) -> Any:
        if e_remoto(endereco, socket.AF_INET):
            raise ErroDeCaptura(f"A captura não pode abrir conexão de rede (create_connection {endereco!r}).")
        return original_create(endereco, *args, **kwargs)

    socket.socket.connect = connect  # type: ignore[assignment]
    socket.socket.connect_ex = connect_ex  # type: ignore[assignment]
    socket.getaddrinfo = getaddrinfo  # type: ignore[assignment]
    socket.create_connection = create_connection  # type: ignore[assignment]


def _bloquear_dotenv() -> None:
    """Qualquer abertura de um arquivo chamado `.env` falha. Cobre `open`, `io.open` e `Path.open/read_*`."""
    abrir_original = io.open

    def e_dotenv(arquivo: Any) -> bool:
        try:
            return Path(os.fsdecode(arquivo)).name == ".env" if not isinstance(arquivo, int) else False
        except TypeError:
            return False

    def abrir(arquivo: Any, *args: Any, **kwargs: Any) -> Any:
        if e_dotenv(arquivo):
            raise ErroDeCaptura("A captura não lê o .env.")
        return abrir_original(arquivo, *args, **kwargs)

    builtins.open = abrir  # type: ignore[assignment]
    io.open = abrir  # type: ignore[assignment]
    os_open = os.open

    def os_abrir(caminho: Any, *args: Any, **kwargs: Any) -> Any:
        if e_dotenv(caminho):
            raise ErroDeCaptura("A captura não lê o .env.")
        return os_open(caminho, *args, **kwargs)

    os.open = os_abrir  # type: ignore[assignment]


def instalar_protecoes() -> None:
    """Sem rede, sem `.env`, sem chave do Gemini no ambiente. Deve rodar antes de importar `remixer`."""
    global _protegido
    if _protegido:
        return
    for variavel in ("GEMINI_API_KEY", "GOOGLE_API_KEY"):
        os.environ.pop(variavel, None)
    _bloquear_rede()
    _bloquear_dotenv()
    _protegido = True


def proibir_chave_gemini() -> None:
    """Depois de importar `remixer`: `tem_chave_gemini` e `carregar_dotenv` passam a falhar se alguém os chamar.

    `carregar_dotenv` é substituído por uma função que não faz nada só no grupo de planejamento, onde o loop
    do agente roda com uma fábrica falsa e chama `carregar_dotenv()` no começo (ver `permitir_dotenv_vazio`).
    """
    import remixer.planejamento as pacote
    import remixer.planejamento.antigravity as antigravity

    def tem_chave_gemini() -> bool:
        raise ErroDeCaptura("A captura não chama tem_chave_gemini().")

    def carregar_dotenv(*_args: Any, **_kwargs: Any) -> None:
        raise ErroDeCaptura("A captura não chama carregar_dotenv().")

    for modulo in (antigravity, pacote):
        modulo.tem_chave_gemini = tem_chave_gemini  # type: ignore[attr-defined]
        modulo.carregar_dotenv = carregar_dotenv  # type: ignore[attr-defined]
    for nome in ("remixer.cli", "remixer.web"):
        if nome in sys.modules:
            sys.modules[nome].tem_chave_gemini = tem_chave_gemini  # type: ignore[attr-defined]


@contextmanager
def permitir_dotenv_vazio() -> Iterator[None]:
    """`_executar_sessao` chama `carregar_dotenv()` antes de olhar a fábrica de agente. Aqui ele não faz nada."""
    import remixer.planejamento as pacote
    import remixer.planejamento.antigravity as antigravity

    guardado = (antigravity.carregar_dotenv, pacote.carregar_dotenv)
    antigravity.carregar_dotenv = pacote.carregar_dotenv = lambda *_a, **_k: None  # type: ignore[assignment]
    try:
        yield
    finally:
        antigravity.carregar_dotenv, pacote.carregar_dotenv = guardado  # type: ignore[assignment]


@contextmanager
def capturar_stderr_nativo() -> Iterator[list[str]]:
    """Captura o que bibliotecas C (libmpg123, libsndfile) escrevem direto no descritor 2. A lista é preenchida ao sair."""
    linhas: list[str] = []
    sys.stderr.flush()
    with tempfile.TemporaryFile(mode="w+b") as temporario:
        original = os.dup(2)
        os.dup2(temporario.fileno(), 2)
        try:
            yield linhas
        finally:
            sys.stderr.flush()
            os.dup2(original, 2)
            os.close(original)
            temporario.seek(0)
            linhas.extend(l for l in temporario.read().decode("utf-8", "replace").splitlines() if l.strip())


# --------------------------------------------------------------------------------------------------
# Interceptação no namespace onde a função é chamada
# --------------------------------------------------------------------------------------------------


@dataclass
class Chamada:
    nome: str
    args: tuple
    kwargs: dict
    resultado: Any


@dataclass
class Registrador:
    chamadas: list[Chamada] = field(default_factory=list)

    def por_nome(self, nome: str) -> list[Chamada]:
        return [c for c in self.chamadas if c.nome == nome]


@contextmanager
def interceptar(alvos: list[tuple[Any, str]], registrador: Registrador, *, rotulo: str | None = None) -> Iterator[None]:
    """Troca `objeto.nome` por um embrulho que guarda argumentos e resultado; restaura ao sair.

    Para registrar a função tal como o código a chama, `objeto` é o módulo onde o nome foi importado
    (`remixer.render` para `butter`; `librosa.feature.spectral` para `estimate_tuning`).
    """
    guardados: list[tuple[Any, str, Any]] = []
    try:
        for objeto, nome in alvos:
            original = getattr(objeto, nome)
            qualificado = rotulo or f"{getattr(objeto, '__name__', type(objeto).__name__)}.{nome}"

            def embrulho(*args: Any, __orig: Callable = original, __nome: str = qualificado, **kwargs: Any) -> Any:
                resultado = __orig(*args, **kwargs)
                registrador.chamadas.append(Chamada(__nome, args, kwargs, resultado))
                return resultado

            embrulho.__wrapped__ = original  # type: ignore[attr-defined]
            guardados.append((objeto, nome, original))
            setattr(objeto, nome, embrulho)
        yield
    finally:
        for objeto, nome, original in reversed(guardados):
            setattr(objeto, nome, original)


# --------------------------------------------------------------------------------------------------
# Contexto: destinos, escritores e manifesto
# --------------------------------------------------------------------------------------------------


def sha256_bytes(dados: bytes) -> str:
    return hashlib.sha256(dados).hexdigest()


def sha256_arquivo(caminho: Path) -> str:
    h = hashlib.sha256()
    with caminho.open("rb") as f:
        for bloco in iter(lambda: f.read(1 << 20), b""):
            h.update(bloco)
    return h.hexdigest()


def sha256_array(a: np.ndarray) -> str:
    """Hash do conteúdo em ordem C, com o dtype no começo para float32 e float64 não se confundirem."""
    a = np.ascontiguousarray(a)
    return sha256_bytes(a.dtype.str.encode() + str(a.shape).encode() + a.tobytes())


@dataclass(frozen=True)
class MusicaReal:
    chave: str  # nome da pasta em .stems/referencias/<chave>/
    titulo: str
    mp3: Path
    pasta_stems: Path | None  # .stems/htdemucs/<musica>_<hash>; None quando a música não foi separada
    job_gui: str | None  # job de 27/11 com o remix.wav e o plano.json


class Contexto:
    """Estado de uma rodada da captura."""

    def __init__(self, versionado: Path, local: Path, *, rodada: str = "a", reais: bool = True) -> None:
        self.versionado = versionado
        self.local = local
        self.rodada = rodada
        self.reais = reais
        self.registro: dict[str, dict[str, Any]] = {}
        self.avisos: list[str] = []
        self.grupo_atual = ""
        self._scratch = tempfile.TemporaryDirectory(prefix="captura-")
        self.scratch = Path(self._scratch.name)
        self._sintetica: Path | None = None

    # ---- músicas -------------------------------------------------------------------------------

    def musicas_reais(self) -> list[MusicaReal]:
        """As quatro músicas das sessões da GUI. Só 'guess' e 'hot-sexy' têm stems e job de 27/11."""
        if not self.reais:
            return []
        sessoes = RAIZ / ".stems" / "gui" / "sessoes"
        stems = RAIZ / ".stems" / "htdemucs"
        definicoes = [
            ("guess", "Guess (Charli XCX)", "Guess_featuring_billie_eilish_-_Charli_XCX", "5be1a1ff214444f2"),
            ("hot-sexy", "Hot & Sexy (Zara Larsson)", "Hot___Sexy_-_Zara_Larsson", "e1358f4eed6c4985"),
            ("danceteria", "Danceteria (Madonna)", "Danceteria_-_Madonna", None),
            ("im-your-girl-right", "I'm your girl right (Tove Lo)", "I_m_your_girl_right_-_Tove_Lo", None),
        ]
        achadas = []
        for chave, titulo, stem, job in definicoes:
            mp3 = next(iter(sorted(sessoes.glob(f"*/{stem}.mp3"))), None)
            if mp3 is None:
                self.avisar(f"MP3 de '{titulo}' não encontrado em .stems/gui/sessoes; música pulada.")
                continue
            pasta = next(iter(sorted(stems.glob(f"{stem}_*"))), None)
            achadas.append(MusicaReal(chave, titulo, mp3, pasta, job))
        return achadas

    def musica_sintetica(self) -> Path:
        """Gera uma vez por rodada a música de `web._gerar_musica_demo` numa pasta temporária."""
        if self._sintetica is None:
            from remixer import web

            pasta = self.scratch / "sintetica"
            web._gerar_musica_demo(pasta)
            self._sintetica = pasta
        return self._sintetica

    # ---- escrita -------------------------------------------------------------------------------

    def avisar(self, mensagem: str) -> None:
        self.avisos.append(mensagem)
        print(f"  aviso: {mensagem}", file=sys.stderr)

    def _destino(self, relativo: str, *, versionado: bool, musica: str | None) -> Path:
        base = self.versionado if versionado else self.local
        if musica:
            if versionado:
                raise ErroDeCaptura("Arquivo de música real não pode ser versionado (D21).")
            base = base / musica
        return base / relativo

    def _registrar(self, caminho: Path, *, origem: str, tolerancia: str, versionado: bool, extra: dict | None = None) -> Path:
        tamanho = caminho.stat().st_size
        if versionado:
            if caminho.suffix.lower() in SUFIXOS_PROIBIDOS:
                raise ErroDeCaptura(f"{caminho.name}: fixture versionada não pode ser áudio (D21).")
            if tamanho > LIMITE_ARQUIVO:
                raise ErroDeCaptura(f"{caminho.name}: {tamanho} bytes passam do limite de {LIMITE_ARQUIVO} por arquivo.")
        if tolerancia not in TOLERANCIAS:
            raise ErroDeCaptura(f"Tolerância desconhecida: {tolerancia}")
        raiz = self.versionado if versionado else self.local
        relativo = caminho.relative_to(raiz).as_posix()
        entrada = {
            "sha256": sha256_arquivo(caminho),
            "bytes": tamanho,
            "origem": origem,
            "grupo": self.grupo_atual,
            "tolerancia": {"tipo": tolerancia, **TOLERANCIAS[tolerancia]},
            "versionado": versionado,
        }
        if extra:
            entrada.update(extra)
        self.registro[("" if versionado else "local:") + relativo] = entrada
        if versionado:
            self.conferir_orcamento()
        return caminho

    def npy(self, relativo: str, dados: np.ndarray, *, origem: str, tolerancia: str, versionado: bool = True,
            musica: str | None = None, extra: dict | None = None) -> Path:
        a = np.ascontiguousarray(dados)
        if a.dtype.str not in DESCRITORES_NPY:
            raise ErroDeCaptura(f"{relativo}: dtype {a.dtype} não é lido pelo parser de .npy do Swift {sorted(DESCRITORES_NPY)}.")
        caminho = self._destino(relativo, versionado=versionado, musica=musica)
        caminho.parent.mkdir(parents=True, exist_ok=True)
        with caminho.open("wb") as f:
            np.lib.format.write_array(f, a, version=(1, 0), allow_pickle=False)
        return self._registrar(caminho, origem=origem, tolerancia=tolerancia, versionado=versionado,
                               extra={"dtype": a.dtype.str, "forma": list(a.shape), **(extra or {})})

    def json(self, relativo: str, dados: Any, *, origem: str, tolerancia: str, versionado: bool = True,
             musica: str | None = None, indentar: bool = False, extra: dict | None = None) -> Path:
        caminho = self._destino(relativo, versionado=versionado, musica=musica)
        caminho.parent.mkdir(parents=True, exist_ok=True)
        # `repr` mais curto do float (o que o Python escreve) volta bit a bit; NaN e Infinity passam como o Python escreve.
        texto = json.dumps(dados, ensure_ascii=False, indent=2 if indentar else None,
                           separators=None if indentar else (",", ":"), default=_serializar_json)
        caminho.write_text(texto + "\n", encoding="utf-8")
        return self._registrar(caminho, origem=origem, tolerancia=tolerancia, versionado=versionado, extra=extra)

    def jsonl(self, relativo: str, linhas: list[Any], *, origem: str, tolerancia: str, versionado: bool = True,
              musica: str | None = None, extra: dict | None = None) -> Path:
        caminho = self._destino(relativo, versionado=versionado, musica=musica)
        caminho.parent.mkdir(parents=True, exist_ok=True)
        with caminho.open("w", encoding="utf-8") as f:
            for linha in linhas:
                f.write(json.dumps(linha, ensure_ascii=False, separators=(",", ":"), default=_serializar_json) + "\n")
        return self._registrar(caminho, origem=origem, tolerancia=tolerancia, versionado=versionado,
                               extra={"linhas": len(linhas), **(extra or {})})

    def texto(self, relativo: str, texto: str, *, origem: str, tolerancia: str, versionado: bool = True,
              musica: str | None = None, extra: dict | None = None) -> Path:
        """Texto gravado exatamente como veio (sem newline acrescentado), para comparações byte a byte."""
        caminho = self._destino(relativo, versionado=versionado, musica=musica)
        caminho.parent.mkdir(parents=True, exist_ok=True)
        caminho.write_bytes(texto.encode("utf-8"))
        return self._registrar(caminho, origem=origem, tolerancia=tolerancia, versionado=versionado, extra=extra)

    def bytes_(self, relativo: str, dados: bytes, *, origem: str, tolerancia: str, versionado: bool = True,
               musica: str | None = None, extra: dict | None = None) -> Path:
        """Para `.mid` e qualquer outro arquivo binário, gravado como veio."""
        caminho = self._destino(relativo, versionado=versionado, musica=musica)
        caminho.parent.mkdir(parents=True, exist_ok=True)
        caminho.write_bytes(dados)
        return self._registrar(caminho, origem=origem, tolerancia=tolerancia, versionado=versionado, extra=extra)

    def registrar_existente(self, caminho: Path, *, origem: str, tolerancia: str, versionado: bool = False,
                            extra: dict | None = None) -> Path:
        """Um arquivo que outra ferramenta gravou (WAV copiado, `.mid`, pesos) e que só precisa constar no manifesto."""
        return self._registrar(caminho, origem=origem, tolerancia=tolerancia, versionado=versionado, extra=extra)

    # ---- orçamento -----------------------------------------------------------------------------

    def conferir_orcamento(self) -> dict[str, Any]:
        total = 0
        maior = ("", 0)
        for arquivo in self.versionado.rglob("*"):
            if not arquivo.is_file():
                continue
            if arquivo.suffix.lower() in SUFIXOS_PROIBIDOS:
                raise ErroDeCaptura(f"{arquivo}: áudio dentro das fixtures versionadas.")
            tamanho = arquivo.stat().st_size
            total += tamanho
            if tamanho > maior[1]:
                maior = (arquivo.name, tamanho)
            if tamanho > LIMITE_ARQUIVO:
                raise ErroDeCaptura(f"{arquivo}: {tamanho} bytes passam do limite de {LIMITE_ARQUIVO} por arquivo.")
        if total > LIMITE_TOTAL:
            raise ErroDeCaptura(f"Fixtures versionadas somam {total} bytes e passam do limite de {LIMITE_TOTAL}.")
        return {"total_bytes": total, "maior_arquivo": maior[0], "maior_bytes": maior[1],
                "limite_arquivo": LIMITE_ARQUIVO, "limite_total": LIMITE_TOTAL}


def _serializar_json(o: Any) -> Any:
    if isinstance(o, np.integer):
        return int(o)
    if isinstance(o, np.floating):
        return float(o)
    if isinstance(o, np.bool_):
        return bool(o)
    if isinstance(o, np.ndarray):
        return o.tolist()
    if isinstance(o, Path):
        return str(o)
    if isinstance(o, (set, frozenset)):
        return sorted(o)
    raise TypeError(f"{type(o).__name__} não é serializável em JSON")


# --------------------------------------------------------------------------------------------------
# Ambiente e manifesto
# --------------------------------------------------------------------------------------------------

PACOTES_DO_AMBIENTE = ("numpy", "scipy", "librosa", "soxr", "pedalboard", "pyloudnorm", "soundfile", "demucs",
                       "torch", "numba", "google-antigravity", "jsonschema")


def versoes_do_ambiente() -> dict[str, Any]:
    """Grupo 'Ambiente' do design: versões que as portas precisam repetir."""
    pacotes = {}
    for nome in PACOTES_DO_AMBIENTE:
        try:
            pacotes[nome] = metadados.version(nome)
        except metadados.PackageNotFoundError:
            pacotes[nome] = None
    import soundfile
    import soxr

    return {
        "python": sys.version.split()[0],
        "pacotes": pacotes,
        "libsndfile": soundfile.__libsndfile_version__,
        "libsoxr": soxr.__libsoxr_version__,
        "plataforma": f"{os.uname().sysname} {os.uname().release} {os.uname().machine}",
    }


def _git(*args: str) -> str:
    try:
        return subprocess.run(["git", *args], cwd=RAIZ, capture_output=True, text=True, check=True).stdout.strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return ""


def commits_do_repositorio() -> dict[str, str]:
    """`commit_tarefa_1_2` é o primeiro commit do Python como está (o que a tag `python-referencia` vai alcançar)."""
    raiz = _git("rev-list", "--max-parents=0", "HEAD").splitlines()
    return {"commit_tarefa_1_2": raiz[0] if raiz else "", "head_na_captura": _git("rev-parse", "HEAD")}


def _tolerancias_definitivas() -> dict[str, Any]:
    """Fixadas pelas tarefas de porta (maior entre 4x o erro observado e o piso); ver tolerancias_definitivas.json."""
    arquivo = Path(__file__).with_name("tolerancias_definitivas.json")
    return json.loads(arquivo.read_text(encoding="utf-8")) if arquivo.is_file() else {}


def escrever_manifesto(ctx: Contexto, *, nao_determinismo: dict[str, Any] | None = None,
                       grupos_rodados: list[str] | None = None) -> None:
    ambiente = versoes_do_ambiente()
    commits = commits_do_repositorio()
    para_versionado = {k: v for k, v in ctx.registro.items() if v["versionado"]}
    para_local = {k.removeprefix("local:"): v for k, v in ctx.registro.items() if not v["versionado"]}
    pesos_json = ctx.local / "pesos" / "pesos.json"  # tarefa 2.10: o hash obtido entra no manifesto, igual ou não ao esperado
    pesos = None
    if pesos_json.is_file():
        d = json.loads(pesos_json.read_text(encoding="utf-8"))
        pesos = {"arquivo": d["arquivo"], **d["obtido"], "esperado": d["esperado"], "confere_com_o_esperado": d["confere_com_o_esperado"],
                 "clone_do_demucs_cpp": d["como_foi_gerado"]["commit"], "checkpoint_de_entrada_sha256": d["como_foi_gerado"]["checkpoint_de_entrada"]["sha256"]}
    base = {
        "esquema": 1,
        "ambiente": ambiente,
        "pesos_ggml": pesos,
        "desvios_e_observacoes": DESVIOS_E_OBSERVACOES,
        "tolerancias_definitivas": _tolerancias_definitivas(),
        **commits,
        "grupos_rodados": grupos_rodados or [],
        "nao_determinismo": nao_determinismo or {},
    }
    ctx.versionado.mkdir(parents=True, exist_ok=True)
    (ctx.versionado / "manifesto.json").write_text(
        json.dumps({**base, "orcamento": ctx.conferir_orcamento() if ctx.versionado.exists() else {},
                    "arquivos": dict(sorted(para_versionado.items()))}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8")
    ctx.local.mkdir(parents=True, exist_ok=True)
    (ctx.local / "manifesto-local.json").write_text(
        json.dumps({**base, "arquivos": dict(sorted(para_local.items()))}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8")


def importar_grupo(nome: str) -> Any | None:
    """Carrega `scripts/captura/<nome>.py`; None se o módulo ainda não existe."""
    try:
        return importlib.import_module(f"captura.{nome}")
    except ModuleNotFoundError as erro:
        if erro.name == f"captura.{nome}":
            return None
        raise
