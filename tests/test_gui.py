"""Testes de integração HTTP da interface gráfica web (remixer/web.py)."""
from __future__ import annotations

import io
import json
import threading
import time
import urllib.error
import urllib.request
import zipfile

import numpy as np
import pytest
import soundfile as sf

from remixer.web import criar_servidor, montar_pedido


@pytest.fixture
def servidor_gui(tmp_path):
    servidor = criar_servidor("127.0.0.1", 0, tmp_path / "cache")
    porta = servidor.server_address[1]
    thread = threading.Thread(target=servidor.serve_forever, daemon=True)
    thread.start()
    yield f"http://127.0.0.1:{porta}"
    servidor.shutdown()
    servidor.server_close()


def _req(url: str, metodo: str = "GET", corpo: bytes | None = None, headers: dict | None = None):
    req = urllib.request.Request(url, data=corpo, headers=headers or {}, method=metodo)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.status, dict(resp.headers), resp.read()


def _aguardar_job(base_url: str, job_id: str, timeout: float = 90.0) -> dict:
    limite = time.monotonic() + timeout
    while time.monotonic() < limite:
        _, _, bruto = _req(f"{base_url}/api/jobs/{job_id}")
        job = json.loads(bruto)
        if job["estado"] in ("concluido", "erro"):
            return job
        time.sleep(0.1)
    raise TimeoutError(f"Job {job_id} não terminou em {timeout}s.")


def test_montar_pedido_combina_prompt_principal_e_extra():
    assert "Instruções extras" in montar_pedido("house 124 BPM", "break longo com piano")
    assert montar_pedido("", "só prompt extra") == "só prompt extra"
    assert montar_pedido("house 124 BPM", "") == "house 124 BPM"


def test_gui_serve_html_e_config(servidor_gui):
    status, headers, html = _req(f"{servidor_gui}/")
    assert status == 200
    assert "text/html" in headers["Content-Type"]
    texto = html.decode("utf-8")
    assert "remix-llm Studio" in texto
    assert "promptExtra" in texto
    assert "dropMix" in texto

    status, _, bruto = _req(f"{servidor_gui}/api/config")
    assert status == 200
    cfg = json.loads(bruto)
    assert "brazilian_bass" in cfg["estilos"]
    ids_gemini = {m["id"] for m in cfg["modelos_gemini"]}
    assert {"gemini-4-carbon", "gemini-4-neon", "gemini-4-hydrogen", "gemini-4-argon", "gemini-3.8-flash"}.issubset(ids_gemini)
    assert "xhigh" in cfg["niveis_thinking"]
    assert "provedores" not in cfg


def test_gui_upload_sanitiza_nome_e_rejeita_formato_invalido(servidor_gui):
    _, _, bruto = _req(f"{servidor_gui}/api/sessoes", metodo="POST")
    sid = json.loads(bruto)["sessao_id"]

    # Formato não-áudio rejeitado com 400
    with pytest.raises(urllib.error.HTTPError) as exc:
        _req(
            f"{servidor_gui}/api/sessoes/{sid}/upload?tipo=mix&nome=script.py",
            metodo="POST",
            corpo=b"print(1)",
            headers={"Content-Type": "application/octet-stream"},
        )
    assert exc.value.code == 400

    # Tentativa de path traversal é sanitizada para o basename seguro
    wav_buf = io.BytesIO()
    sf.write(wav_buf, np.zeros(1000, np.float32), 22050, format="WAV")
    status, _, resp_up = _req(
        f"{servidor_gui}/api/sessoes/{sid}/upload?tipo=mix&nome=../../minha_faixa.wav",
        metodo="POST",
        corpo=wav_buf.getvalue(),
        headers={"Content-Type": "application/octet-stream"},
    )
    assert status == 200
    assert json.loads(resp_up)["musica"] == "minha_faixa.wav"


def test_gui_fluxo_completo_demo_editor_preview_range_midi_e_stems(servidor_gui):
    # 1. Criar sessão e gerar música de teste com 4 stems
    _, _, bruto = _req(f"{servidor_gui}/api/sessoes", metodo="POST")
    sid = json.loads(bruto)["sessao_id"]

    status, _, j_demo = _req(f"{servidor_gui}/api/sessoes/{sid}/musica-teste", metodo="POST")
    assert status == 202
    demo_done = _aguardar_job(servidor_gui, json.loads(j_demo)["job_id"])
    assert demo_done["estado"] == "concluido"
    assert demo_done["resultado"]["sessao"]["musica"] == "musica_teste.wav"
    assert "vocals.wav" in demo_done["resultado"]["sessao"]["stems"]

    # 2. Só analisar
    status, _, j_ana = _req(
        f"{servidor_gui}/api/sessoes/{sid}/executar",
        metodo="POST",
        corpo=json.dumps({"acao": "analisar"}).encode("utf-8"),
        headers={"Content-Type": "application/json"},
    )
    assert status == 202
    ana_done = _aguardar_job(servidor_gui, json.loads(j_ana)["job_id"])
    assert ana_done["estado"] == "concluido"
    assert ana_done["resultado"]["analise"]["bpm"] == pytest.approx(118.0, abs=1.0)

    # 3. Planejar com preset piano_house + prompt extra
    _, _, j_plan = _req(
        f"{servidor_gui}/api/sessoes/{sid}/executar",
        metodo="POST",
        corpo=json.dumps({
            "acao": "planejar",
            "planejador": "regras",
            "estilo": "piano_house",
            "bpm": 124,
            "pedido": "piano house",
            "prompt_extra": "usar tétrades no drop",
        }).encode("utf-8"),
        headers={"Content-Type": "application/json"},
    )
    plan_done = _aguardar_job(servidor_gui, json.loads(j_plan)["job_id"])
    assert plan_done["estado"] == "concluido"
    plano_editado = plan_done["resultado"]["plano"]
    plano_editado["justificativa"] = "Plano editado na GUI com voicing 7."
    plano_editado["secoes"][3]["sintes"][0]["voicing"] = "7"

    # 4. Re-renderizar plano editado com preview parcial (seções 3,4), MIDI e stems ZIP
    _, _, j_ren = _req(
        f"{servidor_gui}/api/sessoes/{sid}/executar",
        metodo="POST",
        corpo=json.dumps({
            "acao": "renderizar",
            "plano_json": plano_editado,
            "secoes": "3,4",
            "exportar_midi": True,
            "exportar_stems": True,
        }).encode("utf-8"),
        headers={"Content-Type": "application/json"},
    )
    ren_done = _aguardar_job(servidor_gui, json.loads(j_ren)["job_id"])
    assert ren_done["estado"] == "concluido", ren_done.get("erro")
    assert set(ren_done["arquivos"]) >= {"remix.wav", "arranjo.mid", "plano.json", "stems_remix.zip"}
    assert ren_done["resultado"]["relatorio"]["lufs_integrado"] is not None
    assert len(ren_done["resultado"]["marcos"]) == 2

    jid = ren_done["job_id"]
    # Streaming HTTP Range (206 Partial Content) do WAV para o player
    status_r, headers_r, pedaco = _req(
        f"{servidor_gui}/api/jobs/{jid}/arquivo/remix.wav",
        headers={"Range": "bytes=0-1023"},
    )
    assert status_r == 206
    assert len(pedaco) == 1024
    assert headers_r["Content-Range"].startswith("bytes 0-1023/")

    # MIDI válido
    status_m, _, midi_bytes = _req(f"{servidor_gui}/api/jobs/{jid}/arquivo/arranjo.mid?download=1")
    assert status_m == 200 and midi_bytes[:4] == b"MThd"

    # ZIP de stems válido
    status_z, _, zip_bytes = _req(f"{servidor_gui}/api/jobs/{jid}/arquivo/stems_remix.zip?download=1")
    assert status_z == 200
    with zipfile.ZipFile(io.BytesIO(zip_bytes)) as zf:
        nomes = set(zf.namelist())
        assert {"vocal.wav", "bateria.wav", "sintes.wav"}.issubset(nomes)
