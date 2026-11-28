import PropertyBased
import Testing


@Suite("Pacote")
struct PacoteTests {
    @Test("PropertyBased resolve e roda")
    func propriedadeTriviall() async {
        await propertyCheck(input: Gen.int(in: 0...1000)) { n in
            #expect(n + 0 == n)
        }
    }
}
