# Changelog

Todas as mudanças relevantes deste projeto são registradas aqui.

O formato segue o [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), com as seções em português. O app ainda não publica
versões numeradas, então as entradas ficam em **Não publicado** até a primeira versão. O histórico anterior a este arquivo está no
`git log`.

## [Não publicado]

### Corrigido

- **Motor (render): as flags da voz com as flags de esticar.** Com a `F-ESTICAR-OPCOES` ou a `F-ESTICAR-CONTINUO` ligada, a
  `F-VOZ-POR-SECAO` e a `F-SWING-VOCAL` sumiam da voz que vai à saída. Isso valia para o bus `vocal`, o master e os sub-buses espaciais
  `vocal_seco` e `vocal_ambiencia` do Atmos, embora o `render.json` listasse as duas em `flags_efetivas`. A voz da segunda passada do
  esticamento recebia só o ganho único.
  - Agora ela recebe os ganhos por seção e o swing.
  - Os ganhos por seção saem da passada sem a flag, como o ganho único, e valem a partir dos começos dos trechos da própria voz esticada.
  - Os renders sem as flags de esticar, e os com elas mas sem as flags da voz, ficam bit a bit iguais aos de antes.
  - Teste: `FlagsDaVozComEsticarTests`.
