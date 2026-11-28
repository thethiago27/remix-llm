"""Regras que o plano precisa cumprir antes de virar áudio.

Trabalha em cima do dict cru (vindo do LLM ou de um JSON editado à mão), para que um plano
malformado vire uma lista de erros legíveis em vez de uma exceção no meio do render.
Os erros voltam para o LLM corrigir; os avisos só são exibidos.
"""
from __future__ import annotations

import math
import re
from dataclasses import dataclass, field

from .dominio import Analise, classe_da_nota

MODOS_VOCAL = ("normal", "loop", "stutter", "nenhum")
EFEITOS = ("filtro_abrindo", "filtro_fechando", "riser", "virada", "pausa_antes_do_drop", "reverb_no_vocal", "sirene",
           "rolo_de_caixa", "impacto")
PADRAO_DE_PASSOS = re.compile(r"^([xo.]{16}|[xo.]{32})?$")  # 1 ou 2 compassos
TIMBRES_BAIXO = ("sintetizado", "808", "slap")
INSTRUMENTOS = ("supersaw", "pluck", "piano", "orgao")
PAPEIS = ("acordes", "arpejo", "melodia")
VOICINGS = ("triade", "5", "7")
KITS = ("house", "funk")
FAIXA_VOLUME = (0.2, 1.5)
RAZAO_BPM = (0.8, 1.25)  # além disso o vocal esticado soa artificial
RAZAO_BPM_CONFORTAVEL = (0.9, 1.12)
MAX_COMPASSOS = 160
TRANSPOSICAO_MAXIMA = 3
STEMS_HARMONIA = frozenset(("harmonia", "other", "instrumental"))


def _eh_int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _eh_num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


@dataclass
class ResultadoValidacao:
    erros: list[str] = field(default_factory=list)
    avisos: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.erros


def validar_plano(
    dados: dict,
    analise: Analise,
    stems_disponiveis: set[str] | frozenset[str] | None = None,
) -> ResultadoValidacao:
    r = ResultadoValidacao()
    if not isinstance(dados, dict):
        r.erros.append("O plano precisa ser um objeto JSON.")
        return r

    _validar_bpm(dados.get("bpm"), analise.bpm, r)

    if dados.get("kit", "house") not in KITS:
        r.erros.append(f"kit deve ser um de {', '.join(KITS)}.")
    tom = dados.get("tom")
    if tom is not None and (not isinstance(tom, dict) or classe_da_nota(tom.get("tonica")) is None
                            or tom.get("modo") not in ("maior", "menor")):
        r.erros.append('tom deve ser {"tonica": "Dó" | "Dó#" | "Réb" | ..., "modo": "maior" | "menor"}.')
    swing = dados.get("swing", 0.0)
    if not _eh_num(swing) or not 0 <= swing <= 0.4:
        r.erros.append("swing deve ser um número entre 0 (reto) e 0.4.")

    transpor = dados.get("transpor_semitons", 0)
    if not _eh_int(transpor) or abs(transpor) > TRANSPOSICAO_MAXIMA:
        r.erros.append(f"transpor_semitons deve ser inteiro entre -{TRANSPOSICAO_MAXIMA} e {TRANSPOSICAO_MAXIMA}.")

    secoes = dados.get("secoes")
    if not isinstance(secoes, list) or not secoes:
        r.erros.append("O plano precisa de uma lista 'secoes' não vazia.")
        return r

    total = 0
    for i, secao in enumerate(secoes, start=1):
        total += _validar_secao(i, secao, analise, r, stems_disponiveis)
    if total > MAX_COMPASSOS:
        r.erros.append(f"O remix tem {total} compassos; o máximo é {MAX_COMPASSOS}.")
    if not any(isinstance(s, dict) and s.get("vocal", "nenhum") != "nenhum" for s in secoes):
        r.avisos.append("Nenhuma seção usa o vocal original; o remix não vai lembrar a música.")
    return r


def _validar_bpm(bpm, bpm_original: float, r: ResultadoValidacao) -> None:
    if not _eh_num(bpm):
        r.erros.append("bpm precisa ser um número.")
        return
    minimo, maximo = (bpm_original * f for f in RAZAO_BPM)
    if not minimo <= bpm <= maximo:
        r.erros.append(
            f"bpm {bpm} está longe demais do original ({bpm_original:.1f}); use entre {minimo:.0f} e {maximo:.0f}."
        )
    elif not RAZAO_BPM_CONFORTAVEL[0] <= bpm / bpm_original <= RAZAO_BPM_CONFORTAVEL[1]:
        r.avisos.append(f"Esticar de {bpm_original:.1f} para {bpm} BPM pode deixar o vocal com artefatos.")


def _validar_secao(
    i: int,
    s,
    analise: Analise,
    r: ResultadoValidacao,
    stems_disponiveis: set[str] | frozenset[str] | None = None,
) -> int:
    prefixo = f"Seção {i}"
    if not isinstance(s, dict):
        r.erros.append(f"{prefixo} precisa ser um objeto.")
        return 0
    nome_secao = s.get("nome")
    if not isinstance(nome_secao, str) or not nome_secao.strip():
        r.erros.append(f"{prefixo}: 'nome' deve ser uma string não vazia.")
        prefixo = f"Seção {i} (sem nome)"
    else:
        prefixo = f"Seção {i} ({nome_secao})"

    compassos = s.get("compassos")
    if not _eh_int(compassos) or not 4 <= compassos <= 32 or compassos % 4:
        r.erros.append(f"{prefixo}: 'compassos' deve ser múltiplo de 4 entre 4 e 32 (recebi {compassos!r}).")
        compassos = 0

    vocal = s.get("vocal", "nenhum")
    if vocal not in MODOS_VOCAL:
        r.erros.append(f"{prefixo}: vocal '{vocal}' inválido; use um de {', '.join(MODOS_VOCAL)}.")

    usa_bateria_original = bool(s.get("bateria_original", False))
    usa_harmonia_original = bool(s.get("harmonia_original", False))
    if stems_disponiveis is not None:
        if usa_bateria_original and "drums" not in stems_disponiveis:
            r.erros.append(
                f"{prefixo}: usa bateria_original, mas não há drums.wav disponível (o separador UVR não separa bateria)."
            )
        if usa_harmonia_original and not (STEMS_HARMONIA & set(stems_disponiveis)):
            r.erros.append(
                f"{prefixo}: usa harmonia_original, mas não há other.wav, harmonia.wav nem instrumental.wav disponível."
            )

    fonte_id = s.get("fonte") or ""
    precisa_fonte = vocal != "nenhum" or usa_bateria_original or usa_harmonia_original
    fonte = analise.secao(fonte_id) if isinstance(fonte_id, str) and fonte_id else None
    if fonte_id and fonte is None:
        ids = ", ".join(x.id for x in analise.secoes)
        r.erros.append(f"{prefixo}: fonte '{fonte_id}' não existe; as seções da original são {ids}.")
    elif precisa_fonte and fonte is None:
        r.erros.append(f"{prefixo}: usa vocal, bateria ou harmonia da original, então precisa de uma 'fonte'.")
    elif fonte is not None and vocal != "nenhum" and fonte.vocal < 0.3:
        r.avisos.append(f"{prefixo}: a fonte {fonte.id} quase não tem vocal ({fonte.vocal:.0%} dos compassos).")

    if vocal == "loop":
        loop = s.get("loop_compassos", 2)
        if not _eh_int(loop) or loop not in (1, 2, 4) or (fonte is not None and loop > fonte.compassos):
            r.erros.append(f"{prefixo}: loop_compassos deve ser 1, 2 ou 4 e caber na fonte.")

    for nome in ("kick", "clap", "hat", "perc"):
        _validar_padrao(prefixo, nome, s.get(nome, ""), r)

    baixo = s.get("baixo")
    if baixo is None:
        baixo = {}
    if not isinstance(baixo, dict):
        r.erros.append(f"{prefixo}: 'baixo' deve ser um objeto com 'padrao' e 'graus'.")
        tem_baixo = False
    else:
        _validar_padrao(prefixo, "baixo.padrao", baixo.get("padrao", ""), r)
        if baixo.get("seguir_original") and fonte is None:
            r.erros.append(f"{prefixo}: baixo.seguir_original precisa de uma 'fonte' para saber quais compassos seguir.")
        if baixo.get("timbre", "sintetizado") not in TIMBRES_BAIXO:
            r.erros.append(f"{prefixo}: baixo.timbre deve ser um de {', '.join(TIMBRES_BAIXO)}.")
        _validar_volume(prefixo, "baixo.volume", baixo.get("volume", 1.0), r)
        graus = baixo.get("graus", [1])
        if not isinstance(graus, list) or not 1 <= len(graus) <= 8 or not all(
            _eh_int(g) and 1 <= g <= 7 for g in graus
        ):
            r.erros.append(f"{prefixo}: baixo.graus deve ser uma lista de 1 a 8 inteiros entre 1 e 7.")
        tem_baixo = bool(baixo.get("padrao"))

    chops = s.get("chops")
    tem_chops = False
    if chops is not None:
        if not isinstance(chops, dict):
            r.erros.append(f"{prefixo}: 'chops' deve ser um objeto com 'padrao' e 'graus'.")
        else:
            padrao_chop = chops.get("padrao", "")
            _validar_padrao(prefixo, "chops.padrao", padrao_chop, r)
            _validar_volume(prefixo, "chops.volume", chops.get("volume", 1.0), r)
            tem_chops = isinstance(padrao_chop, str) and bool(padrao_chop)
            graus_chop = chops.get("graus", [1])
            if not isinstance(graus_chop, list) or not 1 <= len(graus_chop) <= 32 or not all(
                _eh_int(g) and 1 <= g <= 14 for g in graus_chop
            ):
                r.erros.append(f"{prefixo}: chops.graus deve ser uma lista de 1 a 32 inteiros entre 1 e 14.")
            fonte_chop_id = chops.get("fonte") or (fonte_id if isinstance(fonte_id, str) else "")
            fonte_chop = analise.secao(fonte_chop_id) if isinstance(fonte_chop_id, str) and fonte_chop_id else None
            if fonte_chop is None:
                r.erros.append(f"{prefixo}: chops precisam de uma seção com vocal para tirar as sílabas ('fonte').")
            elif tem_chops and fonte_chop.vocal < 0.3:
                r.avisos.append(
                    f"{prefixo}: a fonte {fonte_chop.id} dos chops quase não tem vocal ({fonte_chop.vocal:.0%} dos compassos)."
                )

    sintes = s.get("sintes", [])
    if not isinstance(sintes, list):
        r.erros.append(f"{prefixo}: 'sintes' deve ser uma lista de camadas.")
        sintes = []
    for j, camada in enumerate(sintes, start=1):
        _validar_sinte(f"{prefixo}, sinte {j}", camada, fonte, r)

    fx = s.get("fx", [])
    if not isinstance(fx, list) or any(f not in EFEITOS for f in fx):
        r.erros.append(f"{prefixo}: fx deve ser uma lista com itens de {', '.join(EFEITOS)}.")
        fx_valido: list = []
    else:
        fx_valido = fx

    tem_base = (any(s.get(n) for n in ("kick", "clap", "hat", "perc")) or usa_bateria_original or tem_chops
                or bool(sintes) or usa_harmonia_original or tem_baixo)
    if vocal != "nenhum" and not tem_base and "reverb_no_vocal" not in fx_valido:
        r.avisos.append(f"{prefixo}: vocal separado sem nada por baixo deixa os artefatos da separação expostos.")
    return compassos


def _validar_sinte(prefixo: str, camada, fonte, r: ResultadoValidacao) -> None:
    if not isinstance(camada, dict):
        r.erros.append(f"{prefixo}: cada camada de sinte é um objeto.")
        return
    if camada.get("instrumento") not in INSTRUMENTOS:
        r.erros.append(f"{prefixo}: instrumento deve ser um de {', '.join(INSTRUMENTOS)}.")
    papel = camada.get("papel", "acordes")
    if papel not in PAPEIS:
        r.erros.append(f"{prefixo}: papel deve ser um de {', '.join(PAPEIS)}.")
    _validar_padrao(prefixo, "padrao", camada.get("padrao", ""), r)
    if not camada.get("padrao"):
        r.erros.append(f"{prefixo}: precisa de um 'padrao' dizendo quando tocar.")
    if camada.get("voicing", "triade") not in VOICINGS:
        r.erros.append(f"{prefixo}: voicing deve ser um de {', '.join(VOICINGS)}.")
    _validar_volume(prefixo, "volume", camada.get("volume", 1.0), r)
    oitava = camada.get("oitava", 0)
    if not _eh_int(oitava) or not -2 <= oitava <= 2:
        r.erros.append(f"{prefixo}: oitava deve ser um inteiro entre -2 e 2.")
    graus = camada.get("graus", [])
    if not isinstance(graus, list) or not all(_eh_int(g) and 1 <= g <= 14 for g in graus) or len(graus) > 32:
        r.erros.append(f"{prefixo}: graus deve ser uma lista de até 32 inteiros entre 1 e 14.")
    segue = camada.get("seguir_original", True) and fonte is not None
    if papel == "melodia" and not graus:
        r.erros.append(f"{prefixo}: uma melodia precisa de 'graus' (a nota de cada batida).")
    if papel in ("acordes", "arpejo") and not segue and not graus:
        r.erros.append(f"{prefixo}: sem fonte para seguir os acordes da original, diga os acordes em 'graus' (um por compasso).")


def _validar_padrao(prefixo: str, nome: str, padrao, r: ResultadoValidacao) -> None:
    if not isinstance(padrao, str) or not PADRAO_DE_PASSOS.match(padrao):
        r.erros.append(f"{prefixo}: '{nome}' deve ter 16 ou 32 caracteres entre x, o e . (ou ser \"\").")


def _validar_volume(prefixo: str, nome: str, volume, r: ResultadoValidacao) -> None:
    if not _eh_num(volume) or not FAIXA_VOLUME[0] <= volume <= FAIXA_VOLUME[1]:
        r.erros.append(f"{prefixo}: '{nome}' deve ser um número entre {FAIXA_VOLUME[0]} e {FAIXA_VOLUME[1]}.")
