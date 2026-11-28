/// `SeedSequence` do NumPy 2.4.6 (`bit_generator.pyx`) para uma semente inteira não negativa: o pool de 4 palavras de 32 bits e o `generate_state`.
struct SeedSequenceNumPy: Sendable {
    private static let initA: UInt32 = 0x43b0_d7e5, multA: UInt32 = 0x931e_8875, initB: UInt32 = 0x8b51_f9dd, multB: UInt32 = 0x58f3_8ded
    private static let mixMultL: UInt32 = 0xca01_f9dd, mixMultR: UInt32 = 0x4973_f715

    private var pool: [UInt32] = [0, 0, 0, 0]

    init(semente: UInt64) {
        var entropia: [UInt32] = []  // _coerce_to_uint32_array: palavras de 32 bits, a menos significativa primeiro; 0 vira [0]
        var restante = semente
        if restante == 0 { entropia.append(0) }
        while restante > 0 {
            entropia.append(UInt32(truncatingIfNeeded: restante))
            restante >>= 32
        }
        var hashConst = Self.initA
        for i in 0..<4 { pool[i] = Self.hashmix(i < entropia.count ? entropia[i] : 0, &hashConst) }
        for origem in 0..<4 {
            for destino in 0..<4 where origem != destino {
                pool[destino] = Self.mix(pool[destino], Self.hashmix(pool[origem], &hashConst))
            }
        }
        if entropia.count > 4 {
            for origem in 4..<entropia.count {
                for destino in 0..<4 { pool[destino] = Self.mix(pool[destino], Self.hashmix(entropia[origem], &hashConst)) }
            }
        }
    }

    private static func hashmix(_ valor: UInt32, _ hashConst: inout UInt32) -> UInt32 {
        var v = valor ^ hashConst
        hashConst = hashConst &* multA
        v = v &* hashConst
        return v ^ (v >> 16)
    }

    private static func mix(_ x: UInt32, _ y: UInt32) -> UInt32 {
        let r = mixMultL &* x &- mixMultR &* y
        return r ^ (r >> 16)
    }

    /// `generate_state(n, dtype=uint64)`: 2n palavras de 32 bits lidas em pares little-endian.
    func gerarEstado64(_ n: Int) -> [UInt64] {
        var hashConst = Self.initB
        var palavras: [UInt32] = []
        for i in 0..<(n * 2) {
            var v = pool[i % 4] ^ hashConst
            hashConst = hashConst &* Self.multB
            v = v &* hashConst
            palavras.append(v ^ (v >> 16))
        }
        return (0..<n).map { UInt64(palavras[2 * $0]) | UInt64(palavras[2 * $0 + 1]) << 32 }
    }
}

/// PCG64 do NumPy (`np.random.default_rng(semente)`): LCG de 128 bits com saída XSL-RR, semeado pelo `SeedSequence`. Porta em Swift da mesma
/// do motor (`comum/pcg64.hpp`): o Algoritmo 11 sorteia a sessão A/B no Swift, e a ABI não expõe o gerador do motor (D11).
/// `random()` e o estado depois de semear são conferidos contra as fixtures da tarefa 2.6.
public struct Pcg64: Sendable {
    private var estado: UInt128
    private var inc: UInt128

    private static let multiplicador: UInt128 = (UInt128(2_549_297_995_355_413_924) << 64) + 4_865_540_595_714_422_341

    public init(semente: UInt64) {
        let valores = SeedSequenceNumPy(semente: semente).gerarEstado64(4)
        self.init(estadoInicial: UInt128(valores[0]) << 64 | UInt128(valores[1]), sequenciaInicial: UInt128(valores[2]) << 64 | UInt128(valores[3]))
    }

    /// `pcg_setseq_128_srandom_r`.
    public init(estadoInicial: UInt128, sequenciaInicial: UInt128) {
        estado = 0
        inc = (sequenciaInicial << 1) | 1
        passo()
        estado = estado &+ estadoInicial
        passo()
    }

    private mutating func passo() { estado = estado &* Self.multiplicador &+ inc }

    /// Estado e incremento (para conferir contra o NumPy).
    public var estadoInterno: (estado: UInt128, incremento: UInt128) { (estado, inc) }

    public mutating func proximoUInt64() -> UInt64 {  // avança e só então lê
        passo()
        let alto = UInt64(truncatingIfNeeded: estado >> 64), baixo = UInt64(truncatingIfNeeded: estado)
        let rotacao = UInt64(alto >> 58)
        let valor = alto ^ baixo
        return (valor >> rotacao) | (valor << ((0 &- rotacao) & 63))
    }

    /// `Generator.random()`: 53 bits em [0, 1).
    public mutating func random() -> Double { Double(proximoUInt64() >> 11) * (1.0 / 9_007_199_254_740_992.0) }

    /// Inteiro uniforme em `0..<limite`, sem viés (multiplicação de Lemire com rejeição).
    public mutating func inteiro(abaixoDe limite: Int) -> Int {
        precondition(limite > 0, "limite precisa ser positivo")
        let n = UInt64(limite)
        var m = proximoUInt64().multipliedFullWidth(by: n)
        if m.low < n {
            let corte = (0 &- n) % n
            while m.low < corte { m = proximoUInt64().multipliedFullWidth(by: n) }
        }
        return Int(m.high)
    }

    /// Fisher–Yates, do fim para o começo. Determinístico para a mesma semente, mas não é o `Generator.shuffle` do NumPy (que descarta bits
    /// de outro jeito): o sorteio da sessão A/B não tem referência em Python.
    public mutating func embaralhar<T>(_ itens: inout [T]) {
        guard itens.count > 1 else { return }
        for i in stride(from: itens.count - 1, to: 0, by: -1) {
            let j = inteiro(abaixoDe: i + 1)
            if i != j { itens.swapAt(i, j) }
        }
    }
}
