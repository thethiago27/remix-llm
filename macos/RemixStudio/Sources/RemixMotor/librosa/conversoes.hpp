// Conversões de unidades do librosa 0.11.0: frames, amostras, tempo, Hz, MIDI, notas e escala mel (Slaney e HTK).
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace remix::librosa {

// librosa.frames_to_samples(frames, hop_length=512, n_fft=None)
std::int64_t frames_to_samples(std::int64_t frame, int hop_length = 512, std::optional<int> n_fft = std::nullopt);
std::vector<std::int64_t> frames_to_samples(const std::vector<std::int64_t> &frames, int hop_length = 512,
                                            std::optional<int> n_fft = std::nullopt);

// librosa.samples_to_frames(samples, hop_length=512, n_fft=None)
std::int64_t samples_to_frames(std::int64_t sample, int hop_length = 512, std::optional<int> n_fft = std::nullopt);
std::vector<std::int64_t> samples_to_frames(const std::vector<std::int64_t> &samples, int hop_length = 512,
                                            std::optional<int> n_fft = std::nullopt);

// librosa.samples_to_time / time_to_samples
double samples_to_time(std::int64_t sample, double sr = 22050.0);
std::int64_t time_to_samples(double time, double sr = 22050.0);

// librosa.frames_to_time / time_to_frames
double frames_to_time(std::int64_t frame, double sr = 22050.0, int hop_length = 512,
                      std::optional<int> n_fft = std::nullopt);
std::vector<double> frames_to_time(const std::vector<std::int64_t> &frames, double sr = 22050.0, int hop_length = 512,
                                   std::optional<int> n_fft = std::nullopt);
std::int64_t time_to_frames(double time, double sr = 22050.0, int hop_length = 512,
                            std::optional<int> n_fft = std::nullopt);
std::vector<std::int64_t> time_to_frames(const std::vector<double> &times, double sr = 22050.0, int hop_length = 512,
                                         std::optional<int> n_fft = std::nullopt);

// librosa.hz_to_midi / midi_to_hz / note_to_midi / note_to_hz
double hz_to_midi(double hz);
double midi_to_hz(double midi);
double note_to_midi(const std::string &note, bool round_midi = true);
double note_to_hz(const std::string &note, bool round_midi = true);

// librosa.fft_frequencies / hz_to_mel / mel_to_hz / mel_frequencies
std::vector<double> fft_frequencies(double sr = 22050.0, int n_fft = 2048);
double hz_to_mel(double hz, bool htk = false);
double mel_to_hz(double mel, bool htk = false);
std::vector<double> mel_frequencies(int n_mels = 128, double fmin = 0.0, double fmax = 11025.0, bool htk = false);

}  // namespace remix::librosa
