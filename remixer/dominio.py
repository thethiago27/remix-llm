"""Entidades do domínio: o que a análise descobre sobre a música e o que o plano de remix pede.

Nada aqui depende de librosa, pedalboard ou do LLM, para que as outras camadas possam ser trocadas.
"""
from __future__ import annotations

from dataclasses import asdict, dataclass

import numpy as np

NOMES_NOTAS = ("Dó", "Dó#", "Ré", "Ré#", "Mi", "Fá", "Fá#", "Sol", "Sol#", "Lá", "Lá#", "Si")
BEMOIS = {"Réb": 1, "Mib": 3, "Solb": 6, "Láb": 8, "Sib": 10}
_ALIASES_NOTAS = {
    "Do": 0, "Do#": 1, "Reb": 1, "Re": 2, "Re#": 3, "Mib": 3, "Mi": 4,
    "Fa": 5, "Fa#": 6, "Solb": 6, "Sol": 7, "Sol#": 8, "Lab": 8, "La": 9, "La#": 10, "Sib": 10, "Si": 11,
    "C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4,
    "F": 5, "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11,
}


def classe_da_nota(nome: str) -> int | None:
    """'Dó#' → 1, 'Láb' → 8, 'C#' → 1; None se não for uma nota."""
    if not isinstance(nome, str):
        return None
    limpo = nome.strip()
    if limpo in NOMES_NOTAS:
        return NOMES_NOTAS.index(limpo)
    if limpo in BEMOIS:
        return BEMOIS[limpo]
    return _ALIASES_NOTAS.get(limpo)


@dataclass(frozen=True)
class Tonalidade:
    tonica: int  # classe de altura 0..11 (0 = Dó)
    modo: str  # "maior" | "menor"

    @property
    def nome(self) -> str:
        return f"{NOMES_NOTAS[self.tonica]} {self.modo}"

    @property
    def camelot(self) -> str:
        """Notação da roda de Camelot (8A = Lá menor, 8B = Dó maior)."""
        relativa_maior = self.tonica if self.modo == "maior" else (self.tonica + 3) % 12
        numero = (7 * relativa_maior + 7) % 12 + 1
        return f"{numero}{'B' if self.modo == 'maior' else 'A'}"


@dataclass(frozen=True)
class Secao:
    """Um trecho da música original, sempre em compassos inteiros."""

    id: str  # "S1", "S2"...
    rotulo: str  # seções parecidas recebem a mesma letra (A, B, C...)
    compasso_inicio: int
    compassos: int
    energia: float  # 0..1, relativa às outras seções
    vocal: float  # fração dos compassos com vocal, 0..1


@dataclass(frozen=True)
class Analise:
    bpm: float
    tonalidade: Tonalidade
    inicios_compasso: np.ndarray  # segundos; n_compassos + 1 valores (o último fecha o último compasso)
    secoes: tuple[Secao, ...]
    duracao: float
    notas_baixo: tuple[int, ...] = ()  # classe de altura do baixo em cada compasso; -1 = indefinida
    acordes: tuple[tuple[int, str], ...] = ()  # (tônica, "maior" | "menor" | "5") por compasso; (-1, "") = indefinido

    def nome_do_acorde(self, compasso: int) -> str:
        if compasso >= len(self.acordes) or self.acordes[compasso][0] < 0:
            return "-"
        tonica, qualidade = self.acordes[compasso]
        return NOMES_NOTAS[tonica] + {"menor": "m", "5": "5"}.get(qualidade, "")

    @property
    def n_compassos(self) -> int:
        return len(self.inicios_compasso) - 1

    def secao(self, id_secao: str) -> Secao | None:
        return next((s for s in self.secoes if s.id == id_secao), None)

    def resumo_para_llm(self, stems_disponiveis: set[str] | frozenset[str] | None = None) -> dict:
        """O LLM não ouve: tudo o que ele sabe da música sai daqui."""
        resumo = {
            "bpm": round(self.bpm, 1),
            "tom": self.tonalidade.nome,
            "camelot": self.tonalidade.camelot,
            "duracao_s": round(self.duracao, 1),
            "compassos": self.n_compassos,
            "secoes": [
                {
                    "id": s.id,
                    "rotulo": s.rotulo,
                    "compasso_inicio": s.compasso_inicio,
                    "compassos": s.compassos,
                    "inicio_s": round(float(self.inicios_compasso[s.compasso_inicio]), 1),
                    "energia": s.energia,
                    "vocal": s.vocal,
                    "baixo": " ".join(
                        NOMES_NOTAS[n] if n >= 0 else "-"
                        for n in self.notas_baixo[s.compasso_inicio : s.compasso_inicio + min(s.compassos, 8)]
                    ),
                    "acordes": " ".join(
                        self.nome_do_acorde(k) for k in range(s.compasso_inicio, s.compasso_inicio + min(s.compassos, 8))
                    ) if self.acordes else "",
                }
                for s in self.secoes
            ],
        }
        if stems_disponiveis is not None:
            resumo["stems_disponiveis"] = sorted(stems_disponiveis)
        return resumo

    def para_dict(self) -> dict:
        return {
            "bpm": float(self.bpm),
            "tonalidade": {"tonica": int(self.tonalidade.tonica), "modo": self.tonalidade.modo},
            "inicios_compasso": [float(x) for x in self.inicios_compasso],
            "secoes": [asdict(s) for s in self.secoes],
            "duracao": float(self.duracao),
            "notas_baixo": [int(n) for n in self.notas_baixo],
            "acordes": [[int(t), q] for t, q in self.acordes],
        }

    @classmethod
    def de_dict(cls, dados: dict) -> Analise:
        return cls(
            bpm=float(dados["bpm"]),
            tonalidade=Tonalidade(int(dados["tonalidade"]["tonica"]), str(dados["tonalidade"]["modo"])),
            inicios_compasso=np.array(dados["inicios_compasso"], dtype=float),
            secoes=tuple(Secao(**s) for s in dados["secoes"]),
            duracao=float(dados["duracao"]),
            notas_baixo=tuple(int(n) for n in dados.get("notas_baixo", ())),
            acordes=tuple((int(t), str(q)) for t, q in dados.get("acordes", ())),
        )


@dataclass(frozen=True)
class Baixo:
    padrao: str  # 16 passos por compasso; "" = sem baixo
    graus: tuple[int, ...]  # graus da escala (1..7), um por compasso, em ciclo
    timbre: str = "sintetizado"  # "sintetizado" (house) | "808" (funk/trap) | "slap" (brazilian bass)
    seguir_original: bool = False  # toca a nota do baixo da original em cada compasso da fonte
    volume: float = 1.0  # multiplicador relativo da camada (0.2..1.5)


@dataclass(frozen=True)
class Chops:
    """Melodia nova feita de sílabas da voz original, cada uma afinada numa nota da escala."""

    padrao: str  # 16 ou 32 passos
    graus: tuple[int, ...]  # graus da escala (1..14; 8–14 = oitava de cima), um por batida, em ciclo
    fonte: str = ""  # seção de onde vêm as sílabas; vazio = a fonte da seção
    volume: float = 1.0


@dataclass(frozen=True)
class Sinte:
    """Uma camada de sintetizador: o que toca (instrumento), como (papel) e quando (padrao)."""

    instrumento: str  # supersaw | pluck | piano | orgao
    papel: str  # acordes | arpejo | melodia
    padrao: str  # 16 ou 32 passos; cada batida soa até a próxima
    graus: tuple[int, ...] = ()  # melodia: grau de cada batida (1–14); acordes/arpejo sem seguir_original: grau de cada compasso
    oitava: int = 0
    voicing: str = "triade"  # triade | 5 (tônica, quinta e oitava) | 7 (tétrade diatônica)
    seguir_original: bool = True  # acordes/arpejo tocam os acordes detectados nos compassos da fonte
    volume: float = 1.0


@dataclass(frozen=True)
class SecaoDoPlano:
    nome: str
    compassos: int
    fonte: str  # id da seção original de onde saem vocal e bateria original; "" = nenhuma
    vocal: str  # "normal" | "loop" | "stutter" | "nenhum"
    loop_compassos: int
    bateria_original: bool
    kick: str
    clap: str
    hat: str
    baixo: Baixo
    fx: tuple[str, ...]
    perc: str = ""  # tambor (atabaque), o timbre do tamborzão
    harmonia_original: bool = False  # instrumental da original sem percussão, da mesma fonte do vocal
    chops: Chops | None = None
    sintes: tuple[Sinte, ...] = ()


@dataclass(frozen=True)
class Plano:
    bpm: float
    transpor_semitons: int
    secoes: tuple[SecaoDoPlano, ...]
    justificativa: str = ""
    kit: str = "house"  # "house" | "funk" (seco, saturado, agressivo)
    tom: Tonalidade | None = None  # corrige o tom da análise para melodias, chops e graus (os acordes seguidos não mudam)
    swing: float = 0.0  # atraso das semicolcheias pares, em fração de semicolcheia (0 = reto)

    @property
    def total_compassos(self) -> int:
        return sum(s.compassos for s in self.secoes)

    @classmethod
    def de_dict(cls, dados: dict) -> Plano:
        """Converte um plano já validado (ver validacao.py)."""
        secoes = []
        for s in dados["secoes"]:
            baixo = s.get("baixo") or {}
            secoes.append(
                SecaoDoPlano(
                    nome=s["nome"],
                    compassos=int(s["compassos"]),
                    fonte=s.get("fonte") or "",
                    vocal=s.get("vocal", "nenhum"),
                    loop_compassos=int(s.get("loop_compassos", 2)),
                    bateria_original=bool(s.get("bateria_original", False)),
                    kick=s.get("kick", ""),
                    clap=s.get("clap", ""),
                    hat=s.get("hat", ""),
                    baixo=Baixo(
                        padrao=baixo.get("padrao", ""),
                        graus=tuple(baixo.get("graus") or (1,)),
                        timbre=baixo.get("timbre", "sintetizado"),
                        seguir_original=bool(baixo.get("seguir_original", False)),
                        volume=float(baixo.get("volume", 1.0)),
                    ),
                    fx=tuple(s.get("fx") or ()),
                    perc=s.get("perc", ""),
                    harmonia_original=bool(s.get("harmonia_original", False)),
                    chops=Chops(
                        padrao=s["chops"].get("padrao", ""),
                        graus=tuple(s["chops"].get("graus") or (1,)),
                        fonte=s["chops"].get("fonte", ""),
                        volume=float(s["chops"].get("volume", 1.0)),
                    ) if s.get("chops") else None,
                    sintes=tuple(
                        Sinte(
                            instrumento=c["instrumento"],
                            papel=c.get("papel", "acordes"),
                            padrao=c.get("padrao", ""),
                            graus=tuple(c.get("graus") or ()),
                            oitava=int(c.get("oitava", 0)),
                            voicing=c.get("voicing", "triade"),
                            seguir_original=bool(c.get("seguir_original", True)),
                            volume=float(c.get("volume", 1.0)),
                        )
                        for c in s.get("sintes") or ()
                    ),
                )
            )
        return cls(
            bpm=float(dados["bpm"]),
            transpor_semitons=int(dados.get("transpor_semitons", 0)),
            secoes=tuple(secoes),
            justificativa=dados.get("justificativa", ""),
            kit=dados.get("kit", "house"),
            tom=Tonalidade(classe_da_nota(dados["tom"]["tonica"]), dados["tom"]["modo"]) if dados.get("tom") else None,
            swing=float(dados.get("swing", 0.0)),
        )

    def para_dict(self) -> dict:
        dados = asdict(self)
        if self.tom is not None:
            dados["tom"] = {"tonica": NOMES_NOTAS[self.tom.tonica], "modo": self.tom.modo}
        for s in dados["secoes"]:
            s["baixo"]["graus"] = list(s["baixo"]["graus"])
            s["fx"] = list(s["fx"])
            if s["chops"]:
                s["chops"]["graus"] = list(s["chops"]["graus"])
            s["sintes"] = [{**c, "graus": list(c["graus"])} for c in s["sintes"]]
        return dados

    def filtrar_secoes(self, selecao: str) -> Plano:
        """Seleciona um subconjunto das seções por nome (ex.: 'build,drop') ou índice 1-based ('2,3')."""
        tokens = [t.strip().lower() for t in selecao.split(",") if t.strip()]
        if not tokens:
            return self
        escolhidas = [
            s for idx, s in enumerate(self.secoes, start=1)
            if str(idx) in tokens or s.nome.lower() in tokens
        ]
        if not escolhidas:
            disponiveis = ", ".join(f"{i}:{s.nome}" for i, s in enumerate(self.secoes, start=1))
            raise ValueError(f"Nenhuma seção corresponde a '{selecao}'. Disponíveis: {disponiveis}.")
        return Plano(
            bpm=self.bpm,
            transpor_semitons=self.transpor_semitons,
            secoes=tuple(escolhidas),
            justificativa=self.justificativa,
            kit=self.kit,
            tom=self.tom,
            swing=self.swing,
        )
