import Foundation

extension URLSession {
    /// Uma sessão efêmera que não guarda nada entre requisições: sem cache, sem cookies e sem credenciais. É a base das sessões padrão
    /// do `GerenciadorDePesos` e do `TransporteInteractions`. Cada uma é criada uma vez e dura o processo todo, porque uma `URLSession`
    /// só é solta quando alguém a invalida, e criar uma por chamada sem invalidar acumulava sessões vivas. Como a sessão é compartilhada,
    /// sem esses três armazenamentos nenhuma requisição herda o estado de outra, como acontecia com uma sessão nova por chamada.
    static func efemeraSemEstado() -> URLSession {
        let configuracao = URLSessionConfiguration.ephemeral
        configuracao.urlCache = nil
        configuracao.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuracao.httpCookieStorage = nil
        configuracao.httpShouldSetCookies = false
        configuracao.httpCookieAcceptPolicy = .never
        configuracao.urlCredentialStorage = nil
        return URLSession(configuration: configuracao)
    }
}
