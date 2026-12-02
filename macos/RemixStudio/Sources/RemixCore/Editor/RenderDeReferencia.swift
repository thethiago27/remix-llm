/// O Render de Referência da timeline (Requisito 3.1, R1-M1).
public enum RenderDeReferencia {
    /// O último render com `secoes` vazio cujo `remix.wav` existe; `existe` olha o disco. Ao contrário do preparo do A/B
    /// (`Pipeline.swift:414-422`), que só usa o render sem flags, o perfil (`v2` ou `python`) e as flags não importam.
    public static func escolher(_ renders: [RenderDoProjeto], existe: (RenderDoProjeto) -> Bool) -> RenderDoProjeto? {
        renders.last { $0.secoes.isEmpty && existe($0) }
    }
}
