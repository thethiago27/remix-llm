import RemixMotor
import Testing

@Suite("Bibliotecas vendorizadas")
struct VendorTests {
    @Test("Rubber Band R3 compila, liga e estica por 1,25")
    func rubberBandR3() throws {
        let r = try diagnosticar("vendor_rubberband")
        #expect((r["motor"] as! Int) == 3)
        #expect(abs(numero(r["razao"]) - 1.25) < 0.01)
    }

    @Test("libsoxr HQ compila, liga e reamostra 44.100 para 22.050 Hz")
    func soxrHQ() throws {
        let r = try diagnosticar("vendor_soxr")
        #expect((r["erro"] as! String).isEmpty)
        #expect(abs(inteiro(r["amostras"]) - 22050) <= 64)
        #expect(abs(numero(r["pico"]) - 0.5) < 0.01)
    }

    @Test("demucs.cpp e Eigen com BLAS do Accelerate compilam e ligam")
    func demucsEEigen() throws {
        let r = try diagnosticar("vendor_demucs")
        #expect(numero(r["soma"]) == 512.0)
        #expect((r["bytes_do_modelo"] as! Int) > 0)
    }
}
