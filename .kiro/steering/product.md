# Produto

**RemixStudio** (Remix Studio) é um app nativo para macOS (Apple Silicon, macOS 27+) que transforma uma música (MP3, WAV, AIFF) num remix de estúdio no estilo escolhido, mantendo a voz original limpa, no tempo e no tom. O público principal são DJs de clube e eventos que preparam sets sem abrir uma DAW. O secundário são produtores que exportam stems e MIDI para continuar na DAW.

## Modos
- **Remix** (uma faixa): separação → análise → planejamento → qualidade → render → exportação (WAV master, stems, MIDI, master Dolby Atmos ADM BWF, métricas e relatório do verificador).
- **Set / AutoMix** (várias faixas): ordem do set, transições de DJ, mashups vocais, console DJ e exportação do set com tracklist. Um remix pode ser enviado para um Set.
- **Teste A/B e ABX às cegas**: ferramenta interna para aprovar flags, separadores e planejadores pelo ouvido.

## Princípios
- **O LLM planeja e nunca toca no áudio.** O modelo age como produtor: lê a análise, consulta skills, monta e revisa um plano JSON declarativo (Formato 2) e confere prévias pelo verificador. Quem mixa é o motor C++ determinístico. No chat do editor, o modelo só propõe: a edição entra no plano quando o usuário aplica.
- **Som sintetizado, só pelos instrumentistas.** O remix toca a voz, os stems originais, loops do Catálogo de Sons (Apple Loops) e os músicos do app (`secoes[].instrumentos`, `F-INSTRUMENTOS`): o Swift compõe as notas (`GeracaoMusical/`) e o motor as interpreta e gera o som (`RemixMotor/instrumentos/`). O plano escolhe o músico e a intenção, nunca as notas. As batidas avulsas dos patches de kit do Logic (`secoes[].batidas`) seguem só para impactos, viradas e reforços. Não reintroduza os instrumentos e efeitos removidos em 24/12/2026 (`PartesRemovidas`), nem o código deles.
- **Offline-first.** Sem chave de API, o planejador por regras monta o plano localmente. A rede serve só para as dependências do SwiftPM, para baixar modelos (sempre com confirmação e conferência de SHA-256) e para o LLM escolhido. O áudio não sai da máquina; a única exceção é a `ouvir_previa`, experimental e opt-in.
- **Degradar sem falhar.** Sem modelo opcional, sem letra ou sem chave, o job segue com um aviso no log e no `render.json`.
- **Aprovação objetiva.** Som novo entra atrás de uma flag `experimental` e só vira padrão depois do A/B cego. Validação, lint e métricas do verificador decidem a aprovação; o veredito de um LLM é só informativo.
- **Visual "macOS puro"** (decisão de 20/12/2026): sem identidade de marca, com cores e controles do sistema, no padrão de acabamento do Logic Pro, do Música e do inspetor do Xcode. Remix e Set dividem a mesma janela; os painéis técnicos ficam no inspetor recolhível.

## Planejadores (`TipoDePlanejador`)
`automatico` (Gemini quando há chave, senão regras), `gemini-v2` (agêntico pela Interactions API), `meta` (Meta Model API), `claude-code` e `codex` (CLIs `claude` e `codex` ligadas ao servidor MCP local do app), `gemini` (clássico) e `regras` (offline e determinístico).

## Restrições
- Uso pessoal: o binário é GPL (Rubber Band e código portado do pedalboard e do JUCE) e roda sem App Sandbox nem hardened runtime.
- Só macOS. Não prometa Windows, Linux, mobile ou versão web.
- Compasso 4/4, com seções em múltiplos de 4 compassos.
- A interface é só em português (pt-BR), com os textos direto no código, sem catálogo de strings.
- Não invente preço, licença comercial, data de lançamento, depoimentos ou benchmarks.
- O `PRODUCT.md` ainda cita o site em `site/`, que foi removido. As regras de texto público dele eram do site e não valem para o app.
