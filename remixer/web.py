"""Interface gráfica web local para o remix-llm (Python puro, sem dependências extras).

Inicia um servidor HTTP local (127.0.0.1) com UI estilo estúdio para:
- Upload da música original (e opcionalmente stems e samples customizados)
- Prompt principal + prompt extra, seleção de provedor/modelo LLM ou presets de regras
- Análise musical com visualização de seções/acordes, edição do plano JSON e preview parcial
- Player de áudio com HTTP Range (seeking), relatório pós-render e download de WAV, MIDI e stems (ZIP)

Uso:
    remixer-gui
    python -m remixer.web --port 7860
"""
from __future__ import annotations

import argparse
import json
import re
import threading
import uuid
import webbrowser
import zipfile
from dataclasses import asdict, dataclass, field
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

import numpy as np
import soundfile as sf

from .analise import AnaliseError, analisar, analisar_com_cache
from .critica import analisar_render
from .dominio import Analise, Plano
from .midi import exportar_midi
from .planejamento import (
    ESTILOS,
    MODELO_PADRAO_SDK,
    MODELOS_GEMINI,
    NIVEIS_THINKING,
    ErroAntigravity,
    PlanejadorAntigravity,
    PlanejadorPorRegras,
    PlanoInvalido,
    tem_chave_gemini,
)
from .render import Renderizador
from .separacao import PastaDeStems, SeparadorDemucs, SeparadorUVR, Stems
from .sintese import SR
from .validacao import validar_plano

_ID_SEGURO = re.compile(r"^[a-f0-9]{8,32}$")
_EXT_AUDIO = frozenset((".wav", ".mp3", ".flac", ".ogg", ".m4a", ".aac", ".aiff", ".opus"))
_MAX_UPLOAD_BYTES = 250 * 1024 * 1024  # 250 MB


def _nome_seguro(nome: str, padrao: str = "arquivo.wav") -> str:
    base = Path(nome or padrao).name
    limpo = re.sub(r"[^A-Za-z0-9._-]", "_", base).lstrip(".")
    return limpo or padrao


def montar_pedido(pedido: str, prompt_extra: str = "") -> str:
    """Combina o pedido principal com instruções extras do usuário."""
    principal = (pedido or "").strip()
    extra = (prompt_extra or "").strip()
    if principal and extra:
        return f"{principal}\n\nInstruções extras do usuário:\n{extra}"
    return extra or principal or "remix house, 124 BPM, drop forte no refrão"


@dataclass
class _Sessao:
    id: str
    pasta: Path
    musica: Path | None = None
    stems_dir: Path | None = None
    samples_dir: Path | None = None
    stems: Stems | None = None
    analise: Analise | None = None
    plano_dados: dict | None = None
    lock: threading.Lock = field(default_factory=threading.Lock)

    def resumo(self) -> dict:
        stems_arqs = sorted(p.name for p in self.stems_dir.glob("*.wav")) if self.stems_dir and self.stems_dir.is_dir() else []
        samples_arqs = sorted(p.name for p in self.samples_dir.glob("*.wav")) if self.samples_dir and self.samples_dir.is_dir() else []
        return {
            "sessao_id": self.id,
            "musica": self.musica.name if self.musica else None,
            "stems": stems_arqs,
            "samples": samples_arqs,
            "tem_analise": self.analise is not None,
            "tem_plano": self.plano_dados is not None,
        }


@dataclass
class _Job:
    id: str
    sessao_id: str
    acao: str
    estado: str = "executando"  # executando | concluido | erro
    etapa: str = "Iniciando..."
    progresso: int = 5
    logs: list[str] = field(default_factory=list)
    erro: str | None = None
    resultado: dict | None = None
    arquivos: dict[str, Path] = field(default_factory=dict)

    def registrar(self, etapa: str, progresso: int, mensagem: str | None = None) -> None:
        self.etapa = etapa
        self.progresso = progresso
        self.logs.append(mensagem or etapa)

    def para_dict(self) -> dict:
        return {
            "job_id": self.id,
            "sessao_id": self.sessao_id,
            "acao": self.acao,
            "estado": self.estado,
            "etapa": self.etapa,
            "progresso": self.progresso,
            "logs": list(self.logs),
            "erro": self.erro,
            "resultado": self.resultado,
            "arquivos": sorted(self.arquivos.keys()),
        }


class EstadoStudio:
    """Gerencia sessões de upload, cache e execução assíncrona de jobs do remixer."""

    def __init__(self, pasta_cache: Path):
        self.pasta_cache = pasta_cache
        self._raiz_gui = pasta_cache / "gui"
        self._raiz_gui.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        self._sessoes: dict[str, _Sessao] = {}
        self._jobs: dict[str, _Job] = {}

    def criar_sessao(self) -> _Sessao:
        sid = uuid.uuid4().hex[:16]
        pasta = self._raiz_gui / "sessoes" / sid
        pasta.mkdir(parents=True, exist_ok=True)
        sessao = _Sessao(id=sid, pasta=pasta)
        with self._lock:
            self._sessoes[sid] = sessao
        return sessao

    def obter_sessao(self, sid: str) -> _Sessao | None:
        if not _ID_SEGURO.match(sid):
            return None
        with self._lock:
            return self._sessoes.get(sid)

    def obter_job(self, jid: str) -> _Job | None:
        if not _ID_SEGURO.match(jid):
            return None
        with self._lock:
            return self._jobs.get(jid)

    def salvar_upload(self, sessao: _Sessao, tipo: str, nome: str, conteudo: bytes) -> dict:
        if tipo not in ("mix", "stem", "sample"):
            raise ValueError("Tipo de upload inválido; use mix, stem ou sample.")
        if not conteudo:
            raise ValueError("Arquivo enviado está vazio.")
        nome_limpo = _nome_seguro(nome)
        ext = Path(nome_limpo).suffix.lower()
        if ext not in _EXT_AUDIO:
            raise ValueError(f"Formato '{ext or 'desconhecido'}' não suportado. Use WAV, MP3, FLAC, OGG ou M4A.")

        with sessao.lock:
            if tipo == "mix":
                destino = sessao.pasta / nome_limpo
                destino.write_bytes(conteudo)
                sessao.musica = destino
                sessao.analise = None
                sessao.stems = None
            elif tipo == "stem":
                pasta = sessao.pasta / "stems"
                pasta.mkdir(exist_ok=True)
                destino = pasta / nome_limpo
                destino.write_bytes(conteudo)
                sessao.stems_dir = pasta
                sessao.analise = None
                sessao.stems = None
            else:
                pasta = sessao.pasta / "samples"
                pasta.mkdir(exist_ok=True)
                destino = pasta / nome_limpo
                destino.write_bytes(conteudo)
                sessao.samples_dir = pasta
            return sessao.resumo()

    def limpar_extras(self, sessao: _Sessao, tipo: str) -> dict:
        import shutil

        with sessao.lock:
            if tipo == "stems" and sessao.stems_dir and sessao.stems_dir.exists():
                shutil.rmtree(sessao.stems_dir, ignore_errors=True)
                sessao.stems_dir = None
                sessao.stems = None
                sessao.analise = None
            elif tipo == "samples" and sessao.samples_dir and sessao.samples_dir.exists():
                shutil.rmtree(sessao.samples_dir, ignore_errors=True)
                sessao.samples_dir = None
            return sessao.resumo()

    def iniciar_musica_teste(self, sessao: _Sessao) -> _Job:
        job = self._registrar_job(sessao.id, "musica_teste")
        threading.Thread(target=self._rodar_musica_teste, args=(sessao, job), daemon=True).start()
        return job

    def iniciar_pipeline(self, sessao: _Sessao, opcoes: dict[str, Any]) -> _Job:
        acao = str(opcoes.get("acao", "completo"))
        if acao not in ("completo", "analisar", "planejar", "renderizar"):
            raise ValueError("Ação inválida; use completo, analisar, planejar ou renderizar.")
        job = self._registrar_job(sessao.id, acao)
        threading.Thread(target=self._rodar_pipeline, args=(sessao, job, opcoes), daemon=True).start()
        return job

    def _registrar_job(self, sid: str, acao: str) -> _Job:
        jid = uuid.uuid4().hex[:16]
        job = _Job(id=jid, sessao_id=sid, acao=acao)
        with self._lock:
            self._jobs[jid] = job
        return job

    def _rodar_musica_teste(self, sessao: _Sessao, job: _Job) -> None:
        try:
            job.registrar("Gerando música de teste (118 BPM, Lá menor)...", 30)
            pasta_teste = sessao.pasta / "musica_teste_demo"
            _gerar_musica_demo(pasta_teste)
            with sessao.lock:
                sessao.musica = pasta_teste / "musica_teste.wav"
                sessao.stems_dir = pasta_teste / "stems"
                sessao.stems = None
                sessao.analise = None
                sessao.plano_dados = None
                resumo = sessao.resumo()
            job.arquivos["original.wav"] = pasta_teste / "musica_teste.wav"
            job.resultado = {"sessao": resumo}
            job.registrar("Música de teste pronta (com 4 stems separados)!", 100)
            job.estado = "concluido"
        except Exception as erro:
            job.erro = str(erro)
            job.registrar(f"Erro: {erro}", 100)
            job.estado = "erro"

    def _rodar_pipeline(self, sessao: _Sessao, job: _Job, opcoes: dict[str, Any]) -> None:
        try:
            with sessao.lock:
                musica = sessao.musica
                stems_dir = sessao.stems_dir
                samples_dir = sessao.samples_dir
                analise_existente = sessao.analise
                stems_existentes = sessao.stems
                plano_existente = sessao.plano_dados

            if musica is None or not musica.is_file():
                raise ValueError("Envie primeiro o arquivo de áudio da música (ou gere a música de teste).")

            job.arquivos["original"] = musica
            acao = job.acao
            separador_nome = str(opcoes.get("separador", "demucs"))
            sem_cache = bool(opcoes.get("sem_cache_analise", False))

            # 1. Separação + Análise
            stems = stems_existentes
            analise = analise_existente
            if acao == "analisar" or stems is None or analise is None:
                if stems_dir is not None and (stems_dir / "vocals.wav").exists():
                    job.registrar("Carregando stems enviados...", 15)
                    stems = PastaDeStems(stems_dir).separar(musica)
                elif separador_nome == "uvr":
                    job.registrar("Separando vocal com UVR (pode levar alguns minutos na CPU)...", 15)
                    stems = SeparadorUVR(self.pasta_cache).separar(musica)
                else:
                    job.registrar("Separando stems com Demucs (pode levar alguns minutos na CPU)...", 15)
                    stems = SeparadorDemucs(self.pasta_cache).separar(musica)

                job.registrar("Analisando BPM, tom, seções, baixo e acordes...", 35)
                base = next((stems.caminho(n) for n in ("bass", "instrumental") if stems.tem(n)), None)
                harmonia = next((stems.caminho(n) for n in ("other", "instrumental") if stems.tem(n)), None)
                if sem_cache:
                    analise = analisar(musica, stems.caminho("vocals"), base, harmonia)
                    em_cache = False
                else:
                    analise, em_cache = analisar_com_cache(
                        self.pasta_cache, musica, stems.caminho("vocals"), base, harmonia
                    )
                if em_cache:
                    job.logs.append("Análise reaproveitada do cache em disco.")
                with sessao.lock:
                    sessao.stems = stems
                    sessao.analise = analise

            stems_disponiveis = stems.disponiveis()
            resumo_analise = analise.resumo_para_llm(stems_disponiveis=stems_disponiveis)

            if acao == "analisar":
                job.resultado = {"analise": resumo_analise, "sessao": sessao.resumo()}
                job.registrar("Análise concluída!", 100)
                job.estado = "concluido"
                return

            # 2. Planejamento (ou plano editado à mão)
            plano_custom = opcoes.get("plano_json")
            planejador_llm: Any = None
            nome_modelo_log = ""
            pedido_final = montar_pedido(str(opcoes.get("pedido", "")), str(opcoes.get("prompt_extra", "")))

            if acao == "renderizar" and plano_custom is not None:
                dados = json.loads(plano_custom) if isinstance(plano_custom, str) else plano_custom
                job.registrar("Validando plano editado...", 55)
            elif acao == "renderizar" and plano_existente is not None:
                dados = plano_existente
                job.registrar("Usando plano atual da sessão...", 55)
            else:
                planejador_tipo = str(opcoes.get("planejador", "auto"))
                api_key = str(opcoes.get("api_key", "") or "").strip() or None
                modelo_custom = str(opcoes.get("modelo", "") or "").strip() or None
                thinking_level = str(opcoes.get("thinking", "") or "").strip() or None

                if planejador_tipo == "auto":
                    planejador_tipo = "gemini" if (api_key or tem_chave_gemini()) else "regras"

                if planejador_tipo == "regras":
                    estilo = str(opcoes.get("estilo", "house"))
                    bpm_alvo = float(opcoes.get("bpm", 124.0))
                    job.registrar(f"Montando plano determinístico (preset '{estilo}', {bpm_alvo:g} BPM)...", 55)
                    dados = PlanejadorPorRegras(bpm_alvo=bpm_alvo, estilo=estilo).planejar(
                        analise, stems_disponiveis=stems_disponiveis
                    )
                else:
                    planejador_llm = PlanejadorAntigravity(
                        modelo=modelo_custom,
                        thinking_level=thinking_level,
                        api_key=api_key,
                    )
                    nome_modelo_log = f"Antigravity / {planejador_llm.rotulo_modelo}"
                    job.registrar(f"Pedindo arranjo ao Gemini ({planejador_llm.rotulo_modelo})...", 55)
                    dados = planejador_llm.planejar(analise, pedido_final, stems_disponiveis=stems_disponiveis)

            validacao = validar_plano(dados, analise, stems_disponiveis=stems_disponiveis)
            if not validacao.ok:
                raise PlanoInvalido(validacao.erros)
            for aviso in validacao.avisos:
                job.logs.append(f"Aviso: {aviso}")

            with sessao.lock:
                sessao.plano_dados = dados

            pasta_saida = self._raiz_gui / "jobs" / job.id
            pasta_saida.mkdir(parents=True, exist_ok=True)
            arq_plano = pasta_saida / "plano.json"
            arq_plano.write_text(json.dumps(dados, ensure_ascii=False, indent=2), encoding="utf-8")
            job.arquivos["plano.json"] = arq_plano

            if acao == "planejar":
                job.resultado = {
                    "analise": resumo_analise,
                    "plano": dados,
                    "avisos": validacao.avisos,
                    "sessao": sessao.resumo(),
                }
                job.registrar("Plano pronto! Você pode revisá-lo/editá-lo ou clicar em Renderizar.", 100)
                job.estado = "concluido"
                return

            # 3. Renderização (com preview parcial opcional)
            plano_completo = Plano.de_dict(dados)
            secoes_filtro = str(opcoes.get("secoes", "") or "").strip()
            plano = plano_completo.filtrar_secoes(secoes_filtro) if secoes_filtro else plano_completo
            if secoes_filtro:
                job.logs.append(
                    f"Preview parcial: {len(plano.secoes)}/{len(plano_completo.secoes)} seções "
                    f"({', '.join(s.nome for s in plano.secoes)})."
                )

            job.registrar("Carregando stems e renderizando áudio...", 72)
            audio_stems = {"vocal": stems.carregar("vocals", SR)}
            if stems.tem("drums"):
                audio_stems["bateria"] = stems.carregar("drums", SR)
            quer_revisar = bool(opcoes.get("revisar", False))
            if any(s.harmonia_original for s in plano.secoes) or (quer_revisar and planejador_llm is not None):
                harm = stems.carregar_harmonia(SR)
                if harm is not None:
                    audio_stems["harmonia"] = harm

            renderizador = Renderizador(analise, audio_stems, pasta_samples=samples_dir)
            render = renderizador.renderizar_com_buses(plano)

            job.registrar("Avaliando loudness, balanço voz/base e harmonia...", 84)
            relatorio = analisar_render(render, plano, analise, SR)

            # Loop de crítica opcional com LLM
            if quer_revisar and not relatorio.ok and planejador_llm is not None:
                job.registrar(f"Revisando plano com {nome_modelo_log} a partir da crítica...", 88)
                try:
                    dados_rev = planejador_llm.revisar(
                        analise, pedido_final, dados, relatorio.para_dict(), stems_disponiveis=stems_disponiveis
                    )
                    res_rev = validar_plano(dados_rev, analise, stems_disponiveis=stems_disponiveis)
                    if res_rev.ok:
                        dados = dados_rev
                        with sessao.lock:
                            sessao.plano_dados = dados
                        arq_plano.write_text(json.dumps(dados, ensure_ascii=False, indent=2), encoding="utf-8")
                        plano_completo = Plano.de_dict(dados)
                        plano = plano_completo.filtrar_secoes(secoes_filtro) if secoes_filtro else plano_completo
                        job.registrar("Re-renderizando plano revisado...", 92)
                        render = renderizador.renderizar_com_buses(plano)
                        relatorio = analisar_render(render, plano, analise, SR)
                except (PlanoInvalido, ErroAntigravity, RuntimeError) as err_rev:
                    job.logs.append(f"Revisão automática ignorada ({err_rev}); mantido render inicial.")

            # Salvar WAV, MIDI e Stems ZIP
            job.registrar("Salvando arquivos finais...", 95)
            arq_wav = pasta_saida / "remix.wav"
            sf.write(arq_wav, render.audio.T, SR, subtype="PCM_24")
            job.arquivos["remix.wav"] = arq_wav

            if bool(opcoes.get("exportar_midi", True)):
                arq_midi = pasta_saida / "arranjo.mid"
                exportar_midi(plano, analise, arq_midi)
                job.arquivos["arranjo.mid"] = arq_midi

            if bool(opcoes.get("exportar_stems", False)):
                arq_zip = pasta_saida / "stems_remix.zip"
                pasta_stems_tmp = pasta_saida / "stems_wav"
                pasta_stems_tmp.mkdir(exist_ok=True)
                with zipfile.ZipFile(arq_zip, "w", compression=zipfile.ZIP_STORED) as zf:
                    for nome_bus, bus in sorted(render.buses.items()):
                        caminho_bus = pasta_stems_tmp / f"{nome_bus}.wav"
                        sf.write(caminho_bus, bus.T, SR, subtype="PCM_24")
                        zf.write(caminho_bus, arcname=f"{nome_bus}.wav")
                job.arquivos["stems_remix.zip"] = arq_zip

            job.resultado = {
                "analise": resumo_analise,
                "plano": dados,
                "avisos": validacao.avisos,
                "marcos": [asdict(m) for m in render.marcos],
                "duracao_s": round(render.audio.shape[1] / SR, 1),
                "relatorio": relatorio.para_dict(),
                "relatorio_texto": relatorio.resumo_texto(),
                "sessao": sessao.resumo(),
            }
            job.registrar("Remix pronto!", 100)
            job.estado = "concluido"
        except (AnaliseError, PlanoInvalido, ErroAntigravity, FileNotFoundError, ValueError, json.JSONDecodeError) as erro:
            job.erro = str(erro)
            job.registrar(f"Falha: {erro}", 100)
            job.estado = "erro"
        except Exception as erro:  # pragma: no cover - rede de segurança da thread
            job.erro = f"Erro inesperado: {erro}"
            job.registrar(job.erro, 100)
            job.estado = "erro"


def _gerar_musica_demo(pasta: Path) -> None:
    """Gera a faixa sintética de demonstração (118 BPM, Am-F-C-G) com 4 stems em `pasta`."""
    from scipy.signal import butter, sosfilt

    tempo = 60 / 118
    anacruse = 2 * tempo
    acordes = [(57, 60, 64), (53, 57, 60), (48, 52, 55), (55, 59, 62)]
    raizes = [45, 41, 36, 43]
    estrutura = [(8, "intro"), (16, "verso"), (8, "refrao"), (8, "verso"), (8, "refrao"), (4, "outro")]
    melodia_verso = [(0, 2, 57), (2, 1, 59), (3, 1, 60), (4, 3, 60), (8, 2, 64), (10, 2, 62), (12, 3, 60)]
    melodia_refrao = [(0, 2, 69), (2, 2, 67), (4, 3, 64), (8, 1, 65), (9, 1, 67), (10, 2, 69), (12, 4, 72)]
    rng = np.random.default_rng(3)

    def hz(m: float) -> float:
        return 440.0 * 2 ** ((m - 69) / 12)

    def am(s: float) -> int:
        return int(round(s * SR))

    def somar(bus: np.ndarray, ini_s: float, som: np.ndarray, ganho: float = 1.0) -> None:
        a = am(ini_s)
        b = min(a + len(som), len(bus))
        bus[a:b] += som[: b - a] * ganho

    tk = np.arange(am(0.3)) / SR
    som_kick = np.sin(2 * np.pi * np.cumsum(50 + 90 * np.exp(-tk / 0.04)) / SR) * np.exp(-tk / 0.15)
    tc = np.arange(am(0.2)) / SR
    som_caixa = (
        sosfilt(butter(2, [1500, 6000], "bandpass", fs=SR, output="sos"), rng.standard_normal(len(tc)))
        + 0.4 * np.sin(2 * np.pi * 190 * tc)
    ) * np.exp(-tc / 0.05)
    th = np.arange(am(0.05)) / SR
    som_hat = sosfilt(butter(4, 8000, "highpass", fs=SR, output="sos"), rng.standard_normal(len(th))) * np.exp(-th / 0.012)

    def serra(f: float, dur: float, n_h: int) -> np.ndarray:
        t = np.arange(am(dur)) / SR
        return sum(np.sin(2 * np.pi * f * h * t) / h for h in range(1, n_h))

    def voz(midi: int, dur: float) -> np.ndarray:
        t = np.arange(am(dur)) / SR
        f = hz(midi) * (1 + 0.006 * np.sin(2 * np.pi * 5.5 * t))
        fase = 2 * np.pi * np.cumsum(f) / SR
        fonte = sum(np.sin(h * fase) / h for h in range(1, 25) if hz(midi) * h < 9000)
        form = sum(
            g * sosfilt(butter(2, [c * 0.85, c * 1.15], "bandpass", fs=SR, output="sos"), fonte)
            for c, g in ((800, 1.0), (1200, 0.6), (2600, 0.25))
        )
        env = np.minimum(1, np.minimum(t / 0.03, (dur - t) / 0.06))
        return form * np.clip(env, 0, 1)

    total = anacruse + sum(c for c, _ in estrutura) * 4 * tempo + 2
    n = am(total)
    bateria, baixo, outros, vocal = (np.zeros(n) for _ in range(4))
    somar(bateria, 0, som_hat, 0.3)
    somar(bateria, tempo, som_caixa, 0.3)

    compasso = 0
    for duracao, tipo in estrutura:
        for _ in range(duracao):
            t0 = anacruse + compasso * 4 * tempo
            ac = compasso % 4
            for t_i in range(4):
                tb = t0 + t_i * tempo
                if tipo in ("intro", "outro"):
                    if t_i == 0:
                        somar(bateria, tb, som_kick, 0.9)
                else:
                    if t_i in (0, 2):
                        somar(bateria, tb, som_kick, 1.0)
                    if t_i in (1, 3):
                        somar(bateria, tb, som_caixa, 0.6 if tipo == "verso" else 0.8)
                for meio in (0, 0.5):
                    somar(bateria, tb + meio * tempo, som_hat, 0.25 if tipo != "refrao" else 0.35)
                if tipo != "intro":
                    nb = am(tempo * 0.9)
                    somar(baixo, tb, serra(hz(raizes[ac]), tempo * 0.9, 8) * np.exp(-np.arange(nb) / SR / 0.4), 0.5)
            for nota in acordes[ac]:
                somar(outros, t0, serra(hz(nota), 4 * tempo, 6), 0.06 if tipo != "refrao" else 0.09)
            if tipo in ("verso", "refrao"):
                mel = melodia_verso if tipo == "verso" else melodia_refrao
                meia = (compasso % 2) * 8
                for passo, dur_c, nota in mel:
                    if meia <= passo < meia + 8:
                        somar(vocal, t0 + (passo - meia) * tempo / 2, voz(nota, dur_c * tempo / 2), 0.25 if tipo == "verso" else 0.4)
            compasso += 1

    stems = {"drums": bateria, "bass": baixo, "other": outros, "vocals": vocal}
    pasta_stems = pasta / "stems"
    pasta_stems.mkdir(parents=True, exist_ok=True)
    pico = max(np.abs(sum(stems.values())).max(), 1e-9) / 0.9
    for nome, audio in stems.items():
        sf.write(pasta_stems / f"{nome}.wav", (audio / pico).astype(np.float32), SR)
    sf.write(pasta / "musica_teste.wav", (sum(stems.values()) / pico).astype(np.float32), SR)


def criar_servidor(host: str = "127.0.0.1", port: int = 7860, pasta_cache: Path = Path(".stems")) -> ThreadingHTTPServer:
    estado = EstadoStudio(pasta_cache)
    html_ui = Path(__file__).with_name("web_ui.html").read_text(encoding="utf-8")

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args: Any) -> None:  # silencia spam no terminal
            pass

        def _enviar_json(self, dados: Any, status: int = HTTPStatus.OK) -> None:
            corpo = json.dumps(dados, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(corpo)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(corpo)

        def _ler_json(self) -> dict:
            tamanho = int(self.headers.get("Content-Length", "0"))
            if tamanho > 5 * 1024 * 1024:
                raise ValueError("Payload JSON grande demais.")
            bruto = self.rfile.read(tamanho) if tamanho else b"{}"
            return json.loads(bruto.decode("utf-8"))

        def _enviar_arquivo(self, caminho: Path, download: bool = False) -> None:
            if not caminho.is_file():
                self._enviar_json({"erro": "Arquivo não encontrado."}, HTTPStatus.NOT_FOUND)
                return
            ext = caminho.suffix.lower()
            tipo = {
                ".wav": "audio/wav",
                ".mp3": "audio/mpeg",
                ".flac": "audio/flac",
                ".ogg": "audio/ogg",
                ".m4a": "audio/mp4",
                ".mid": "audio/midi",
                ".json": "application/json; charset=utf-8",
                ".zip": "application/zip",
            }.get(ext, "application/octet-stream")
            total = caminho.stat().st_size
            inicio, fim = 0, total - 1
            status = HTTPStatus.OK
            faixa = self.headers.get("Range")
            if faixa and faixa.startswith("bytes="):
                partes = faixa[6:].split("-", 1)
                if partes[0]:
                    inicio = int(partes[0])
                if len(partes) > 1 and partes[1]:
                    fim = min(int(partes[1]), total - 1)
                if inicio < 0 or inicio >= total or fim < inicio:
                    self.send_response(HTTPStatus.REQUESTED_RANGE_NOT_SATISFIABLE)
                    self.send_header("Content-Range", f"bytes */{total}")
                    self.end_headers()
                    return
                status = HTTPStatus.PARTIAL_CONTENT

            comprimento = fim - inicio + 1
            self.send_response(status)
            self.send_header("Content-Type", tipo)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(comprimento))
            if status == HTTPStatus.PARTIAL_CONTENT:
                self.send_header("Content-Range", f"bytes {inicio}-{fim}/{total}")
            if download:
                self.send_header("Content-Disposition", f'attachment; filename="{caminho.name}"')
            self.end_headers()
            with caminho.open("rb") as f:
                f.seek(inicio)
                restante = comprimento
                while restante > 0:
                    bloco = f.read(min(65536, restante))
                    if not bloco:
                        break
                    self.wfile.write(bloco)
                    restante -= len(bloco)

        def do_GET(self) -> None:
            url = urlparse(self.path)
            partes = [p for p in url.path.split("/") if p]
            query = parse_qs(url.query)

            if not partes:
                corpo = html_ui.encode("utf-8")
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(corpo)))
                self.end_headers()
                self.wfile.write(corpo)
                return

            if partes == ["api", "config"]:
                self._enviar_json({
                    "estilos": list(ESTILOS),
                    "modelos_gemini": list(MODELOS_GEMINI),
                    "modelo_padrao_sdk": MODELO_PADRAO_SDK,
                    "niveis_thinking": list(NIVEIS_THINKING),
                    "gemini_configurado": tem_chave_gemini(),
                })
                return

            if len(partes) == 3 and partes[:2] == ["api", "jobs"]:
                job = estado.obter_job(partes[2])
                if job is None:
                    self._enviar_json({"erro": "Job não encontrado."}, HTTPStatus.NOT_FOUND)
                else:
                    self._enviar_json(job.para_dict())
                return

            if len(partes) == 5 and partes[:2] == ["api", "jobs"] and partes[3] == "arquivo":
                job = estado.obter_job(partes[2])
                if job is None or partes[4] not in job.arquivos:
                    self._enviar_json({"erro": "Arquivo não encontrado."}, HTTPStatus.NOT_FOUND)
                    return
                baixar = query.get("download", ["0"])[0] == "1"
                self._enviar_arquivo(job.arquivos[partes[4]], download=baixar)
                return

            self._enviar_json({"erro": "Rota não encontrada."}, HTTPStatus.NOT_FOUND)

        def do_POST(self) -> None:
            url = urlparse(self.path)
            partes = [p for p in url.path.split("/") if p]
            query = parse_qs(url.query)

            try:
                if partes == ["api", "sessoes"]:
                    sessao = estado.criar_sessao()
                    self._enviar_json(sessao.resumo(), HTTPStatus.CREATED)
                    return

                if len(partes) == 4 and partes[:2] == ["api", "sessoes"]:
                    sessao = estado.obter_sessao(partes[2])
                    if sessao is None:
                        self._enviar_json({"erro": "Sessão não encontrada."}, HTTPStatus.NOT_FOUND)
                        return
                    acao = partes[3]
                    if acao == "upload":
                        tamanho = int(self.headers.get("Content-Length", "0"))
                        if tamanho <= 0 or tamanho > _MAX_UPLOAD_BYTES:
                            self._enviar_json({"erro": "Tamanho de arquivo inválido (máx. 250 MB)."}, HTTPStatus.BAD_REQUEST)
                            return
                        tipo = query.get("tipo", ["mix"])[0]
                        nome = query.get("nome", ["musica.wav"])[0]
                        conteudo = self.rfile.read(tamanho)
                        resumo = estado.salvar_upload(sessao, tipo, nome, conteudo)
                        self._enviar_json(resumo)
                        return
                    if acao == "limpar":
                        corpo = self._ler_json()
                        resumo = estado.limpar_extras(sessao, str(corpo.get("tipo", "")))
                        self._enviar_json(resumo)
                        return
                    if acao == "musica-teste":
                        job = estado.iniciar_musica_teste(sessao)
                        self._enviar_json(job.para_dict(), HTTPStatus.ACCEPTED)
                        return
                    if acao == "executar":
                        opcoes = self._ler_json()
                        job = estado.iniciar_pipeline(sessao, opcoes)
                        self._enviar_json(job.para_dict(), HTTPStatus.ACCEPTED)
                        return

                self._enviar_json({"erro": "Rota não encontrada."}, HTTPStatus.NOT_FOUND)
            except (ValueError, json.JSONDecodeError) as erro:
                self._enviar_json({"erro": str(erro)}, HTTPStatus.BAD_REQUEST)

    return ThreadingHTTPServer((host, port), Handler)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="remixer-gui", description="Interface web local do remix-llm.")
    parser.add_argument("--host", default="127.0.0.1", help="endereço de escuta (padrão: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=7860, help="porta HTTP local (padrão: 7860)")
    parser.add_argument("--cache", default=".stems", help="pasta de cache de stems, análises e sessões da GUI")
    parser.add_argument("--sem-navegador", action="store_true", help="não abre o navegador automaticamente")
    args = parser.parse_args(argv)

    servidor = criar_servidor(args.host, args.port, Path(args.cache))
    porta_real = servidor.server_address[1]
    url = f"http://{args.host}:{porta_real}"
    print(f"remix-llm Studio rodando em {url}  (Ctrl+C para encerrar)")
    if not args.sem_navegador:
        threading.Timer(0.4, lambda: webbrowser.open(url)).start()
    try:
        servidor.serve_forever()
    except KeyboardInterrupt:
        print("\nEncerrando remix-llm Studio...")
    finally:
        servidor.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
