"""Converte o Mel-Band RoFormer Vocals (`ZFTurbo/Music-Source-Separation-Training` v1.0.0,
checkpoint MIT `model_vocals_mel_band_roformer_sdr_8.42.ckpt`, 33,7M parâmetros) para CoreML FP16:
  `mix` Float32 [1, 2, 131584] -> `vocals` Float32/Float16 [1, 2, 131584] (44,1 kHz estéreo)

Reproduz integralmente o `MelBandRoformer` em PyTorch puro com STFT/iSTFT real (`Conv1d` /
`ConvTranspose1d` sobre base de Fourier janelada Hann 2048, hop 512, `zero_dc=True`), RoPE
pré-computado e matriz estática de média das bandas mel (sem ops complexos, sem `scatter_add_`
e sem `flash_attn`).

Valida em 3 etapas antes de empacotar:
  1. Paridade numérica do modelo real vs PyTorch original com `torch.stft`/`torch.istft` (`max_diff <= 1e-4`);
  2. CoreML FP32 vs PyTorch na música inteira (`SDR >= 55 dB`);
  3. CoreML FP16 vs PyTorch na música inteira (`SDR >= 30 dB`) + benchmark de ComputeUnits.

Uso:
  tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/converter_roformer.py \
      tools/conversao-coreml/saida \
      --musica .stems/gui/sessoes/c62c221ec34e48c2/Guess_featuring_billie_eilish_-_Charli_XCX.mp3 \
      --referencia .stems/referencias/guess/roformer
"""

import argparse
import hashlib
import math
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

AQUI = Path(__file__).resolve().parent
ATRASO_DO_MP3 = 529
CHECKPOINT = AQUI / "checkpoints" / "roformer" / "model_vocals_mel_band_roformer_sdr_8.42.ckpt"
SHA256_DO_CHECKPOINT = "d9ce706b49cebf0af018590d8deb47ad5434987bf8f7bd3a87a4e5e8c30acb26"
URL_DO_CHECKPOINT = (
    "https://github.com/ZFTurbo/Music-Source-Separation-Training/releases/download/v1.0.0/"
    "model_vocals_mel_band_roformer_sdr_8.42.ckpt"
)

TAXA = 44100
COMPRIMENTO_BLOCO = 131584  # chunk_size oficial do YAML (257 * 512 = 2,98 s)
N_FFT = 2048
HOP_LENGTH = 512
NUM_BANDS = 60
DIM = 192
DEPTH = 8
HEADS = 8
DIM_HEAD = 64
QUADROS_T = COMPRIMENTO_BLOCO // HOP_LENGTH + 1  # 258 quadros com center=True

MAXIMO_DA_TROCA = 1e-4
SDR_MINIMO_FP32 = 55.0
SDR_MINIMO_FP16 = 30.0


def sha256(caminho: Path) -> str:
    h = hashlib.sha256()
    with open(caminho, "rb") as f:
        for bloco in iter(lambda: f.read(1 << 20), b""):
            h.update(bloco)
    return h.hexdigest()


def _hz_para_mel_slaney(freqs: np.ndarray) -> np.ndarray:
    f_sp = 200.0 / 3.0
    mels = freqs / f_sp
    min_log_hz = 1000.0
    min_log_mel = min_log_hz / f_sp
    logstep = np.log(6.4) / 27.0
    return np.where(freqs >= min_log_hz, min_log_mel + np.log(np.maximum(freqs, 1e-12) / min_log_hz) / logstep, mels)


def _mel_para_hz_slaney(mels: np.ndarray) -> np.ndarray:
    f_sp = 200.0 / 3.0
    freqs = f_sp * mels
    min_log_hz = 1000.0
    min_log_mel = min_log_hz / f_sp
    logstep = np.log(6.4) / 27.0
    return np.where(mels >= min_log_mel, min_log_hz * np.exp(logstep * (mels - min_log_mel)), freqs)


def construir_mascara_mel(sr: int = TAXA, n_fft: int = N_FFT, n_mels: int = NUM_BANDS) -> np.ndarray:
    """Fórmula Slaney exata de `librosa.filters.mel(sr=44100, n_fft=2048, n_mels=60) > 0` com DC e Nyquist garantidos."""
    fftfreqs = np.fft.rfftfreq(n=n_fft, d=1.0 / sr)
    mel_f = _mel_para_hz_slaney(np.linspace(_hz_para_mel_slaney(np.array(0.0)), _hz_para_mel_slaney(np.array(sr / 2.0)), n_mels + 2))
    fdiff = np.diff(mel_f)
    ramps = np.subtract.outer(mel_f, fftfreqs)
    weights = np.zeros((n_mels, len(fftfreqs)), dtype=np.float32)
    for i in range(n_mels):
        lower = -ramps[i] / fdiff[i]
        upper = ramps[i + 2] / fdiff[i + 1]
        weights[i] = np.maximum(0.0, np.minimum(lower, upper))
    weights[0, 0] = 1.0
    weights[-1, -1] = 1.0
    return weights > 0


class RMSNorm(nn.Module):
    def __init__(self, dim: int):
        super().__init__()
        self.scale = dim ** 0.5
        self.gamma = nn.Parameter(torch.ones(dim))

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        # Evita `F.normalize` -> MIL `reduce_l2_norm` (que diverge na CPU BNNS para vetores longos com norma ~1e-7)
        # e usa `pow(x, 2)` para manter toda a normalização em FP32 via `ops_fp32` sem underflow de FP16.
        nrm = torch.sqrt(torch.pow(x, 2).sum(dim=-1, keepdim=True)).clamp_min(1e-12)
        return (x / nrm) * self.scale * self.gamma


class FeedForward(nn.Module):
    def __init__(self, dim: int, mult: int = 4):
        super().__init__()
        dim_inner = int(dim * mult)
        self.net = nn.Sequential(
            RMSNorm(dim),
            nn.Linear(dim, dim_inner),
            nn.GELU(),
            nn.Identity(),
            nn.Linear(dim_inner, dim),
            nn.Identity(),
        )

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return self.net(x)


class RotaryFixo(nn.Module):
    """RoPE com tabela cos/sin pré-computada para comprimento fixo (tempo=258 ou freq=60)."""

    def __init__(self, dim_head: int, seq_len: int):
        super().__init__()
        self.seq_len = seq_len
        self.dim_head = dim_head
        self.register_buffer("freqs", torch.zeros(dim_head // 2))
        self.register_buffer("cos_tab", torch.ones(1, 1, seq_len, dim_head), persistent=False)
        self.register_buffer("sin_tab", torch.zeros(1, 1, seq_len, dim_head), persistent=False)

    def atualizar_tabelas(self):
        pos = torch.arange(self.seq_len, dtype=torch.float32)
        ang = torch.outer(pos, self.freqs.float()).repeat_interleave(2, dim=-1)
        self.cos_tab.copy_(ang.cos().view(1, 1, self.seq_len, self.dim_head))
        self.sin_tab.copy_(ang.sin().view(1, 1, self.seq_len, self.dim_head))

    def aplicar(self, x: torch.Tensor) -> torch.Tensor:
        # x: [B, H, N, D]
        b, h, n, d = x.shape
        pares = x.reshape(b, h, n, d // 2, 2)
        rot = torch.stack((-pares[..., 1], pares[..., 0]), dim=-1).reshape(b, h, n, d)
        return x * self.cos_tab + rot * self.sin_tab


class Attention(nn.Module):
    def __init__(self, dim: int, heads: int, dim_head: int, seq_len: int):
        super().__init__()
        self.heads = heads
        self.dim_head = dim_head
        self.scale = dim_head ** -0.5
        dim_inner = heads * dim_head
        self.rotary_embed = RotaryFixo(dim_head, seq_len)
        self.norm = RMSNorm(dim)
        self.to_qkv = nn.Linear(dim, dim_inner * 3, bias=False)
        self.to_gates = nn.Linear(dim, heads)
        self.to_out = nn.Sequential(nn.Linear(dim_inner, dim, bias=False), nn.Identity())

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        b, n, _ = x.shape
        x = self.norm(x)
        qkv = self.to_qkv(x).reshape(b, n, 3, self.heads, self.dim_head).permute(2, 0, 3, 1, 4)
        q, k, v = qkv[0], qkv[1], qkv[2]
        q = self.rotary_embed.aplicar(q)
        k = self.rotary_embed.aplicar(k)
        sim = torch.matmul(q, k.transpose(-2, -1)) * self.scale
        attn = F.softmax(sim, dim=-1)
        out = torch.matmul(attn, v)
        gates = torch.sigmoid(self.to_gates(x)).transpose(1, 2).unsqueeze(-1)
        out = (out * gates).transpose(1, 2).reshape(b, n, self.heads * self.dim_head)
        return self.to_out(out)


class TransformerBloco(nn.Module):
    def __init__(self, dim: int, heads: int, dim_head: int, seq_len: int):
        super().__init__()
        self.layers = nn.ModuleList([
            nn.ModuleList([Attention(dim, heads, dim_head, seq_len), FeedForward(dim, mult=4)])
        ])
        self.norm = RMSNorm(dim)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        for attn, ff in self.layers:
            x = attn(x) + x
            x = ff(x) + x
        return self.norm(x)


class BandSplit(nn.Module):
    def __init__(self, dim: int, dim_inputs: tuple[int, ...]):
        super().__init__()
        self.dim_inputs = dim_inputs
        self.to_features = nn.ModuleList([nn.Sequential(RMSNorm(d), nn.Linear(d, dim)) for d in dim_inputs])

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        partes = x.split(self.dim_inputs, dim=-1)
        return torch.stack([fn(p) for p, fn in zip(partes, self.to_features)], dim=-2)


class MaskEstimator(nn.Module):
    def __init__(self, dim: int, dim_inputs: tuple[int, ...], mult: int = 4):
        super().__init__()
        dim_hidden = dim * mult
        self.to_freqs = nn.ModuleList([
            nn.Sequential(
                nn.Sequential(nn.Linear(dim, dim_hidden), nn.Tanh(), nn.Linear(dim_hidden, d * 2)),
                nn.GLU(dim=-1),
            )
            for d in dim_inputs
        ])

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        # x: [B, T, 60, dim]
        partes = x.unbind(dim=-2)
        return torch.cat([fn(p) for p, fn in zip(partes, self.to_freqs)], dim=-1)


class MelBandRoformerCoreML(nn.Module):
    """Mel-Band RoFormer (stereo, 1 stem vocals) com STFT/iSTFT reais e agregação estática de bandas."""

    def __init__(self, usar_stft_real: bool = True):
        super().__init__()
        self.usar_stft_real = usar_stft_real
        freqs_per_band_np = construir_mascara_mel(TAXA, N_FFT, NUM_BANDS)
        freqs_per_band = torch.from_numpy(freqs_per_band_np)
        n_bins = N_FFT // 2 + 1  # 1025

        repeated = torch.arange(n_bins).unsqueeze(0).expand(NUM_BANDS, n_bins)
        freq_indices_mono = repeated[freqs_per_band]  # [K_mono]
        freq_indices_stereo = (freq_indices_mono.unsqueeze(1) * 2 + torch.arange(2)).reshape(-1)  # [2 * K_mono]
        num_freqs_per_band = freqs_per_band.sum(dim=1).tolist()
        num_bands_per_freq = freqs_per_band.sum(dim=0).float()  # [1025]
        dim_inputs = tuple(2 * f * 2 for f in num_freqs_per_band)  # 2 (complex) * f * 2 (stereo)

        self.register_buffer("freq_indices_stereo", freq_indices_stereo, persistent=False)
        # Matriz fixa de média das bandas sobrepostas: [K_mono, 1025] pré-dividida por num_bands_per_freq
        k_mono = freq_indices_mono.shape[0]
        matriz_media = torch.zeros(k_mono, n_bins, dtype=torch.float32)
        for k in range(k_mono):
            f_idx = int(freq_indices_mono[k].item())
            matriz_media[k, f_idx] = 1.0 / float(num_bands_per_freq[f_idx].item())
        self.register_buffer("matriz_media", matriz_media, persistent=False)

        # Base de Fourier real (Hann 2048, normalized=False, incluindo DC e Nyquist = 1025 bins)
        n = torch.arange(N_FFT, dtype=torch.float64)
        f = torch.arange(n_bins, dtype=torch.float64)
        janela = torch.hann_window(N_FFT, periodic=True, dtype=torch.float64)
        ang = 2.0 * math.pi * f[:, None] * n[None, :] / N_FFT
        base_stft = torch.cat([janela * torch.cos(ang), -janela * torch.sin(ang)], dim=0)  # [2050, 2048]
        self.register_buffer("base_stft", base_stft.float()[:, None, :], persistent=False)

        dobro = torch.full((n_bins,), 2.0, dtype=torch.float64)
        dobro[0] = 1.0
        dobro[-1] = 1.0
        escala_istft = torch.cat([dobro, dobro], dim=0) / float(N_FFT)
        self.register_buffer("escala_istft", escala_istft.float()[None, :, None], persistent=False)
        self.register_buffer("janela2", (janela ** 2).float()[None, None, :], persistent=False)
        # Máscara para zero_dc=True: zera bin 0 (real e imag)
        mascara_dc = torch.ones(1, n_bins, 1, dtype=torch.float32)
        mascara_dc[0, 0, 0] = 0.0
        self.register_buffer("mascara_dc", mascara_dc, persistent=False)
        self.register_buffer("janela_hann", janela.float(), persistent=False)

        self.layers = nn.ModuleList([
            nn.ModuleList([
                TransformerBloco(DIM, HEADS, DIM_HEAD, QUADROS_T),
                TransformerBloco(DIM, HEADS, DIM_HEAD, NUM_BANDS),
            ])
            for _ in range(DEPTH)
        ])
        self.band_split = BandSplit(DIM, dim_inputs)
        self.mask_estimators = nn.ModuleList([MaskEstimator(DIM, dim_inputs, mult=4)])

    def atualizar_rope(self):
        for bloco in self.layers:
            for tr in bloco:
                for attn, _ in tr.layers:
                    attn.rotary_embed.atualizar_tabelas()

    def _stft_real(self, audio: torch.Tensor) -> tuple[torch.Tensor, torch.Tensor]:
        # audio: [2, L] -> (re, im) cada um [2, 1025, T]
        x = F.pad(audio.unsqueeze(1), (N_FFT // 2, N_FFT // 2), mode="reflect")
        z = F.conv1d(x, self.base_stft, stride=HOP_LENGTH)  # [2, 2050, T]
        n_bins = N_FFT // 2 + 1
        return z[:, :n_bins, :], z[:, n_bins:, :]

    def _istft_real(self, re: torch.Tensor, im: torch.Tensor) -> torch.Tensor:
        # re, im: [2, 1025, T] -> [2, L] (reaproveita `base_stft` escalado por `dobro / N_FFT`, economizando ~16,8 MB)
        z = torch.cat([re, im], dim=1) * self.escala_istft  # [2, 2050, T]
        y = F.conv_transpose1d(z, self.base_stft, stride=HOP_LENGTH)  # [2, 1, L + 2048]
        env = F.conv_transpose1d(torch.ones(1, 1, re.shape[-1], dtype=re.dtype), self.janela2, stride=HOP_LENGTH)
        pad = N_FFT // 2
        y = y[:, 0, pad : pad + COMPRIMENTO_BLOCO] / env[0, 0, pad : pad + COMPRIMENTO_BLOCO]
        return y

    def forward(self, mix: torch.Tensor) -> torch.Tensor:
        # mix: [1, 2, 131584]
        audio = mix[0]  # [2, L]
        if self.usar_stft_real:
            sr, si = self._stft_real(audio)  # [2, 1025, T]
            # Monta [2050, T, 2] na ordem (f*2 + ch)
            stft_ri = torch.stack([sr, si], dim=-1).permute(1, 0, 2, 3).reshape(2050, QUADROS_T, 2)
        else:
            stft_c = torch.stft(audio, n_fft=N_FFT, hop_length=HOP_LENGTH, win_length=N_FFT, window=self.janela_hann,
                                normalized=False, return_complex=True)
            stft_ri = torch.view_as_real(stft_c).permute(1, 0, 2, 3).reshape(2050, QUADROS_T, 2)

        # Seleciona frequências de todas as 60 bandas (stereo intercalado) -> [1, T, 2*K_mono*2]
        x_sel = torch.index_select(stft_ri, dim=0, index=self.freq_indices_stereo)  # [2*K_mono, T, 2]
        x = x_sel.permute(1, 0, 2).reshape(1, QUADROS_T, -1)

        x = self.band_split(x)  # [1, T, 60, 192]

        for time_tr, freq_tr in self.layers:
            # Time transformer: [60, T, 192]
            xt = x[0].transpose(0, 1)
            xt = time_tr(xt)
            # Freq transformer: [T, 60, 192]
            xf = xt.transpose(0, 1)
            xf = freq_tr(xf)
            x = xf.unsqueeze(0)

        # Mask estimator: [1, T, 2*K_mono*2] -> reshape [T, K_mono, 2(stereo), 2(re/im)]
        masks = self.mask_estimators[0](x)[0]  # [T, 2*K_mono*2]
        k_mono = self.matriz_media.shape[0]
        masks = masks.reshape(QUADROS_T, k_mono, 2, 2)  # [T, K_mono, stereo, ri]
        # Média sobre bandas sobrepostas via matmul fixo: [T, stereo, ri, K_mono] @ [K_mono, 1025] -> [T, stereo, ri, 1025]
        masks_avg = torch.matmul(masks.permute(0, 2, 3, 1), self.matriz_media)  # [T, 2, 2, 1025]
        # -> mr, mi: [2, 1025, T]
        mr = masks_avg[:, :, 0, :].permute(1, 2, 0)
        mi = masks_avg[:, :, 1, :].permute(1, 2, 0)

        if self.usar_stft_real:
            # Multiplicação complexa real: (sr + j*si) * (mr + j*mi)
            out_r = (sr * mr - si * mi) * self.mascara_dc
            out_i = (sr * mi + si * mr) * self.mascara_dc
            recon = self._istft_real(out_r, out_i)
        else:
            stft_s = stft_ri.reshape(1025, 2, QUADROS_T, 2).permute(1, 0, 2, 3)  # [2, 1025, T, 2]
            sr0, si0 = stft_s[..., 0], stft_s[..., 1]
            out_r = (sr0 * mr - si0 * mi) * self.mascara_dc
            out_i = (sr0 * mi + si0 * mr) * self.mascara_dc
            out_c = torch.complex(out_r, out_i)
            recon = torch.istft(out_c, n_fft=N_FFT, hop_length=HOP_LENGTH, win_length=N_FFT, window=self.janela_hann,
                                normalized=False, return_complex=False, length=COMPRIMENTO_BLOCO)

        return recon.unsqueeze(0)


def carregar_roformer(usar_stft_real: bool) -> MelBandRoformerCoreML:
    if sha256(CHECKPOINT) != SHA256_DO_CHECKPOINT:
        sys.exit(f"{CHECKPOINT.name}: SHA-256 diferente do esperado ({SHA256_DO_CHECKPOINT[:12]}…). Baixe de {URL_DO_CHECKPOINT}.")
    sd = torch.load(str(CHECKPOINT), map_location="cpu", weights_only=True)
    modelo = MelBandRoformerCoreML(usar_stft_real=usar_stft_real)
    incompat = modelo.load_state_dict(sd, strict=True)
    assert not incompat.missing_keys and not incompat.unexpected_keys
    modelo.atualizar_rope()
    return modelo.eval()


def ler_musica(caminho: Path, taxa: int = TAXA) -> np.ndarray:
    import soundfile
    with tempfile.TemporaryDirectory() as pasta:
        wav = Path(pasta) / "musica.wav"
        subprocess.run(["/usr/bin/afconvert", "-f", "WAVE", "-d", f"LEF32@{taxa}", "-c", "2", str(caminho), str(wav)], check=True)
        dados, sr = soundfile.read(str(wav), dtype="float32", always_2d=True)
        assert dados.shape[1] == 2 and sr == taxa
    musica = dados.T
    if caminho.suffix.lower() == ".mp3":
        musica = np.concatenate([np.zeros((2, ATRASO_DO_MP3), np.float32), musica[:, :-ATRASO_DO_MP3]], axis=1)
    return musica.copy()


def separar_vocal_como_o_app(prever_bloco, musica: np.ndarray, comprimento: int = COMPRIMENTO_BLOCO) -> np.ndarray:
    """Overlap-add sin²/cos² com cruzamento de 25% (sem normalização global), idêntico a `RefinoVocalEmBlocos` do Swift."""
    n = musica.shape[1]
    cruzamento = comprimento // 4
    inicios = list(range(0, max(n - cruzamento, 1), comprimento - cruzamento))
    i = np.arange(cruzamento, dtype=np.float64)
    sobe = (np.sin(np.pi / 2 * (i + 0.5) / cruzamento) ** 2).astype(np.float32)
    desce = (np.cos(np.pi / 2 * (i + 0.5) / cruzamento) ** 2).astype(np.float32)
    vocal = np.zeros((2, n), np.float32)
    for w, inicio in enumerate(inicios):
        m = min(comprimento, n - inicio)
        entrada = np.zeros((1, 2, comprimento), np.float32)
        entrada[0, :, :m] = musica[:, inicio:inicio + m]
        saida = np.asarray(prever_bloco(entrada), np.float32)[0, :, :m]
        peso = np.ones(m, np.float32)
        if w > 0:
            peso[:cruzamento] = sobe
        if w < len(inicios) - 1:
            peso[comprimento - cruzamento:] = desce
        vocal[:, inicio:inicio + m] += peso * saida
    return vocal


def sdr(referencia, estimado) -> float:
    ref = np.asarray(referencia, np.float64)
    est = np.asarray(estimado, np.float64)
    erro = np.sum((ref - est) ** 2)
    return float("inf") if erro == 0 else 10.0 * math.log10(np.sum(ref ** 2) / erro)


def compilar(pacote: Path, destino: Path) -> Path:
    with tempfile.TemporaryDirectory() as pasta:
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(pacote), pasta], check=True, capture_output=True)
        if destino.exists():
            shutil.rmtree(destino)
        shutil.move(str(Path(pasta) / (pacote.stem + ".mlmodelc")), destino)
    return destino


def main():
    import coremltools as ct

    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("saida", type=Path)
    parser.add_argument("--musica", type=Path, required=True)
    parser.add_argument("--inicio", type=float, default=60.0)
    parser.add_argument("--precisao", choices=("fp16", "fp32"), default="fp16")
    parser.add_argument("--referencia", type=Path)
    parser.add_argument("--reusar-referencia", action="store_true", help="reaproveita vocals.wav já gravado em --referencia")
    args = parser.parse_args()
    args.saida.mkdir(parents=True, exist_ok=True)
    torch.set_grad_enabled(False)

    modelo_ref = carregar_roformer(usar_stft_real=False)
    modelo_real = carregar_roformer(usar_stft_real=True)
    print(f"Mel-Band RoFormer {CHECKPOINT.name}: {sum(p.numel() for p in modelo_real.parameters()) / 1e6:.2f} M params, bloco {COMPRIMENTO_BLOCO}", flush=True)

    musica = ler_musica(args.musica)
    a = min(int(args.inicio * TAXA), max(0, musica.shape[1] - COMPRIMENTO_BLOCO))
    trecho = musica[:, a : a + COMPRIMENTO_BLOCO][None].astype(np.float32)

    orig_trecho = modelo_ref(torch.from_numpy(trecho)).numpy()
    real_trecho = modelo_real(torch.from_numpy(trecho)).numpy()
    diff = float(np.abs(orig_trecho - real_trecho).max())
    print(f"1. troca STFT/iSTFT real: max_diff={diff:.3g} | SDR={sdr(orig_trecho, real_trecho):.1f} dB", flush=True)
    if diff > MAXIMO_DA_TROCA:
        sys.exit(f"STFT real divergiu ({diff:.3g} > {MAXIMO_DA_TROCA})")

    ref_wav = (args.referencia / "vocals.wav") if args.referencia else None
    if args.reusar_referencia and ref_wav is not None and ref_wav.exists():
        import soundfile
        dados_ref, sr_ref = soundfile.read(str(ref_wav), dtype="float32", always_2d=True)
        assert sr_ref == TAXA and dados_ref.shape[1] == 2
        inteira = dados_ref.T.copy()
        print(f"referência reaproveitada de {ref_wav} ({inteira.shape[1]} amostras)", flush=True)
    else:
        t0 = time.perf_counter()
        inteira = separar_vocal_como_o_app(lambda x: modelo_ref(torch.from_numpy(x)).numpy(), musica)
        print(f"música inteira pelo PyTorch: {musica.shape[1]} amostras em {time.perf_counter() - t0:.1f} s", flush=True)
        if ref_wav is not None:
            import soundfile
            args.referencia.mkdir(parents=True, exist_ok=True)
            soundfile.write(str(ref_wav), inteira.T, TAXA, subtype="FLOAT")
            print(f"referência gravada em {ref_wav}", flush=True)

    rastreado = torch.jit.trace(modelo_real, torch.from_numpy(trecho), check_trace=False)

    pacotes = {}
    # Armazena os 33,7M pesos Lineares 2D em FP16 via `constexpr_cast` com execução em FP32, preservando
    # a base STFT/iSTFT (3D), tabelas RoPE (4D) e `matriz_media` ([*, 1025]) em FP32: reduz o artefato à metade (~80 MB)
    # e mantém SDR > 70 dB na música inteira em `CPU_ONLY` (GPU falha com OOM em M4 no grafo de 2975 ops do RoFormer).
    from coremltools.converters.mil.mil import Builder as mb
    from coremltools.converters.mil.mil.passes.graph_pass import AbstractGraphPass
    from coremltools.converters.mil.mil.passes.helper import block_context_manager
    from coremltools.converters.mil.mil.passes.pass_pipeline import PassPipeline
    from coremltools.converters.mil.mil.passes.pass_registry import PASS_REGISTRY, register_pass

    if "custom::comprimir_lineares_fp16" not in PASS_REGISTRY.passes:
        @register_pass(namespace="custom")
        class comprimir_lineares_fp16(AbstractGraphPass):
            def apply(self, prog):
                for f in prog.functions.values():
                    self._aplicar_bloco(f)

            @block_context_manager
            def _aplicar_bloco(self, block):
                for op in list(block.operations):
                    for sub in op.blocks:
                        self._aplicar_bloco(sub)
                    if op.op_type == "const" and op.val is not None and op.val.val is not None:
                        arr = op.val.val
                        if isinstance(arr, np.ndarray) and arr.dtype == np.float32 and arr.ndim == 2 and arr.size >= 256 and arr.shape[1] != 1025:
                            if np.all(np.isfinite(arr)) and float(np.max(np.abs(arr))) < 65000.0:
                                novo = mb.constexpr_cast(
                                    source_val=arr.astype(np.float16),
                                    output_dtype="fp32",
                                    before_op=op,
                                    name=op.name + "_fp16",
                                )
                                op.enclosing_block.replace_uses_of_var_after_op(
                                    anchor_op=op, old_var=op.outputs[0], new_var=novo
                                )
                                block.remove_ops([op])

    etapas = [("fp32", False, SDR_MINIMO_FP32)]
    if args.precisao == "fp16":
        etapas.append(("fp16", True, SDR_MINIMO_FP16))
    for nome, comprimir_fp16, minimo in etapas:
        pacote = args.saida / f"melband-roformer-vocals-{nome}.mlpackage"
        if pacote.exists():
            shutil.rmtree(pacote)
        kwargs_pass = {}
        if comprimir_fp16:
            pipeline = PassPipeline.DEFAULT
            pipeline.append_pass("custom::comprimir_lineares_fp16")
            kwargs_pass["pass_pipeline"] = pipeline
        mlmodel = ct.convert(
            rastreado,
            inputs=[ct.TensorType(name="mix", shape=(1, 2, COMPRIMENTO_BLOCO), dtype=np.float32)],
            outputs=[ct.TensorType(name="vocals", dtype=np.float32)],
            convert_to="mlprogram",
            compute_precision=ct.precision.FLOAT32,
            minimum_deployment_target=ct.target.macOS15,
            **kwargs_pass,
        )
        mlmodel.short_description = "Mel-Band RoFormer Vocals (ZFTurbo MIT) em CoreML: mix [1,2,131584] -> vocals [1,2,131584]"
        mlmodel.save(str(pacote))
        pacotes[nome] = pacote

        ml = ct.models.MLModel(str(pacote), compute_units=ct.ComputeUnit.CPU_ONLY)
        _ = ml.predict({"mix": trecho})
        t_pred = time.perf_counter()
        saida_tr = np.asarray(ml.predict({"mix": trecho})["vocals"], dtype=np.float32)
        dt = time.perf_counter() - t_pred
        pelo_coreml = separar_vocal_como_o_app(lambda x: ml.predict({"mix": x})["vocals"], musica)
        sdr_int = sdr(inteira, pelo_coreml)
        sdr_tr = sdr(orig_trecho, saida_tr)
        print(f"{'2' if nome == 'fp32' else '3'}. CoreML {nome} CPU: {dt:.2f} s/bloco | SDR inteira={sdr_int:.1f} dB (trecho={sdr_tr:.1f} dB)", flush=True)
        if (not math.isfinite(sdr_int)) or sdr_int < minimo:
            sys.exit(f"CoreML {nome} abaixo do limite ou NaN ({sdr_int:.1f} dB < {minimo} dB)")

    identificador = f"melband-roformer-vocals-{args.precisao}-v1"
    compilado = compilar(pacotes[args.precisao], args.saida / f"{identificador}.mlmodelc")
    zip_ = args.saida / f"{identificador}.mlmodelc.zip"
    zip_.unlink(missing_ok=True)
    subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(compilado), str(zip_)], check=True)
    for p in pacotes.values():
        shutil.rmtree(p, ignore_errors=True)
    h = sha256(zip_)
    print(f"\nArtefato: {zip_}")
    print(f"Tamanho:  {zip_.stat().st_size} bytes")
    print(f"SHA-256:  {h}")


if __name__ == "__main__":
    main()
