import Foundation
import RemixMotor
import Testing

/// Ponteiro de job para tasks: `rm_job_cancelar` é seguro em qualquer thread (é o contrato da ABI).
private struct HandleDeJob: @unchecked Sendable { let ponteiro: OpaquePointer? }

@Suite("ABI C do motor")
struct ABITests {
    @Test("o motor nasce com a configuração, recusa JSON inválido e é destruído")
    func ciclodoMotor() {
        let motor = rm_motor_criar(#"{"threads": 2, "cache_compassos_mb": 16}"#)
        #expect(motor != nil)
        rm_motor_destruir(motor)
        #expect(rm_motor_criar("{não é json") == nil)
        #expect(rm_motor_criar("[1, 2]") == nil)
        let padrao = rm_motor_criar(nil)
        #expect(padrao != nil)
        rm_motor_destruir(padrao)
        rm_motor_destruir(nil)  // destruir nulo é seguro
    }

    @Test("cancelar o job é idempotente, em qualquer quantidade e de qualquer thread")
    func cancelamentoRepetido() async {
        let job = rm_job_criar(nil, nil)
        #expect(job != nil)
        rm_job_cancelar(job)
        rm_job_cancelar(job)
        let handle = HandleDeJob(ponteiro: job)
        await withTaskGroup(of: Void.self) { grupo in
            for _ in 0..<8 { grupo.addTask { rm_job_cancelar(handle.ponteiro) } }
        }
        rm_job_destruir(job)
        rm_job_cancelar(nil)
        rm_job_destruir(nil)
    }

    @Test("o áudio nasce zerado, aceita escrita antes de selar e vira só leitura depois")
    func selagemDoAudio() {
        let audio = rm_audio_criar(2, 100, 44100)
        #expect(audio != nil)
        #expect(rm_audio_canais(audio) == 2)
        #expect(rm_audio_amostras(audio) == 100)
        #expect(rm_audio_taxa(audio) == 44100)
        #expect(rm_audio_canal(audio, 1)![99] == 0)
        let canal = rm_audio_canal_mutavel(audio, 1)
        #expect(canal != nil)
        canal![3] = 0.25
        #expect(rm_audio_canal_mutavel(audio, 2) == nil)  // canal fora da faixa
        rm_audio_selar(audio)
        #expect(rm_audio_canal_mutavel(audio, 1) == nil)  // selado: nada de escrita
        #expect(rm_audio_canal(audio, 1)![3] == 0.25)
        #expect(rm_audio_canal(audio, 0)![3] == 0)
        rm_audio_destruir(audio)
    }

    @Test("o áudio rejeita argumentos inválidos e alinha cada canal em 64 bytes")
    func argumentosDoAudio() {
        #expect(rm_audio_criar(0, 10, 44100) == nil)
        #expect(rm_audio_criar(1, -1, 44100) == nil)
        #expect(rm_audio_criar(1, 10, 0) == nil)
        #expect(rm_audio_criar(1, 10, .infinity) == nil)
        #expect(rm_audio_criar(1, 10, .nan) == nil)
        let vazio = rm_audio_criar(1, 0, 22050)
        #expect(vazio != nil)
        rm_audio_destruir(vazio)
        let audio = rm_audio_criar(2, 1000, 44100)
        for canal in 0..<2 {
            let endereco = UInt(bitPattern: rm_audio_canal(audio, Int32(canal)))
            #expect(endereco % 64 == 0)
        }
        rm_audio_destruir(audio)
    }

    @Test("gravações simultâneas no mesmo caminho não colidem no temporário: o arquivo final é de uma delas, íntegro, sem temporário sobrando")
    func gravacoesSimultaneas() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("wav-simultaneo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let destino = pasta.appendingPathComponent("saida.wav")
        let trava = NSLock()
        var sucessos = 0
        // dois tamanhos alternados: se os temporários colidissem, as escritas se misturariam num arquivo só
        DispatchQueue.concurrentPerform(iterations: 8) { i in
            let audio = rm_audio_criar(2, Int64(i.isMultiple(of: 2) ? 1000 : 50_000), 44100)!
            defer { rm_audio_destruir(audio) }
            var erro: OpaquePointer?
            let status = rm_audio_gravar_wav(audio, destino.path, 16, &erro)
            if erro != nil { rm_texto_destruir(erro) }
            trava.lock()
            if status == RM_OK { sucessos += 1 }
            trava.unlock()
        }
        #expect(sucessos == 8)
        #expect(try FileManager.default.contentsOfDirectory(atPath: pasta.path) == ["saida.wav"], "sobrou um temporário")
        let bytes = try Data(contentsOf: destino)
        let tamanhoDoData = bytes.withUnsafeBytes { $0.load(fromByteOffset: 40, as: UInt32.self) }
        #expect(Int(tamanhoDoData) == bytes.count - 44, "o cabeçalho não descreve o arquivo que ficou")
        #expect([4_000, 200_000].contains(Int(tamanhoDoData)), "o arquivo final não é nenhuma das gravações inteiras")
    }

    @Test("erro com mensagem: argumento ausente devolve RM_ERRO_ENTRADA, a mensagem e a saída nula")
    func erroComMensagem() {
        // até a tarefa 30.5, o rm_detalhar_analise era o último stub ("não implementado"); com ele pronto, nenhuma função da ABI é stub
        var erro: OpaquePointer?
        var saida: OpaquePointer?
        let status = rm_detalhar_analise(nil, nil, nil, nil, &saida, &erro)
        #expect(status == RM_ERRO_ENTRADA && saida == nil)
        #expect(consumir(erro) == "rm_detalhar_analise: argumento ausente.")
    }

    @Test("primitiva desconhecida e JSON inválido viram RM_ERRO_ENTRADA com mensagem")
    func erroDeEntradaNoDiagnostico() {
        var erro: OpaquePointer?
        #expect(rm_diagnostico(nil, "nao_existe", "{}", nil, nil, nil, &erro) == RM_ERRO_ENTRADA)
        #expect(consumir(erro).contains("desconhecida"))
        #expect(rm_diagnostico(nil, "np_soma", "{ruim", nil, nil, nil, &erro) == RM_ERRO_ENTRADA)
        #expect(consumir(erro).contains("JSON inválido"))
        #expect(rm_diagnostico(nil, "np_soma", "{}", nil, nil, nil, &erro) == RM_ERRO_ENTRADA)  // falta "valores"
        #expect(consumir(erro).contains("parâmetros inválidos"))
    }

    @Test("o progresso do job chega ao callback C, com a primeira e a última atualização")
    func progressoDoJob() throws {
        let r = try diagnosticar("progresso_limite", #"{"chamadas": 100000, "intervalo_ms": 50}"#)
        #expect(inteiro(r["entregues"]) < 40)  // 100 mil chamadas, no máximo ~20 por segundo
        #expect(numero(r["primeira"]) == 0)
        #expect(numero(r["ultima"]) == 1)
    }
}
