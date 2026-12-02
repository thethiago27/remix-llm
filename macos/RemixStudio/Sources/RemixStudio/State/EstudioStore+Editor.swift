import Foundation
import RemixCore

/// A ponte do editor de remix (design, "A ponte EstudioStore+Editor.swift"): uma extensão num arquivo novo, que só usa o que o
/// `EstudioStore` não esconde (F21), então o `EstudioStore.swift` não muda. O resto da ponte chega nas tasks 4 e 6.
extension EstudioStore {
    /// A pasta de um render do projeto aberto, pelo `resolverCaminho` do repositório; `nil` sem projeto ou com um caminho que sai da pasta
    /// do projeto.
    func pasta(doRender render: RenderDoProjeto) -> URL? {
        guard let id = projeto?.id else { return nil }
        return try? repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: id)
    }
}
