/// Os quatro stems do Demucs, na ordem do motor (drums, bass, other, vocals), todos com a mesma taxa e o mesmo tamanho do mix.
public struct StemsSeparados: Sendable {
    public let drums: AudioNativo
    public let bass: AudioNativo
    public let other: AudioNativo
    public let vocals: AudioNativo

    public init(drums: AudioNativo, bass: AudioNativo, other: AudioNativo, vocals: AudioNativo) {
        self.drums = drums
        self.bass = bass
        self.other = other
        self.vocals = vocals
    }
}
