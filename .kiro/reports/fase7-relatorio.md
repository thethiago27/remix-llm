# Relatório da Fase 7: remoção do Python (27.2 a 29)

Data: 01/12/2026. Início 14:25, fim 15:05 (-04): 40 min de 240. Item `it_aa747317`. O Mac ficou na tomada e não dormiu.
Base: `/Users/thiagosouza/remix-llm`, `main` em `a247e77`. Commits locais no `main`, um por pasta, sem push.
Logs: `.build/tmp/fase7/`. Nenhum Python rodou. Nenhum teste Swift chama Python. Nenhuma tolerância mudou. Nenhum `.skip` nem `.disabled`.

Duas mudanças chegaram durante o trabalho:

- **Sem cópia de segurança** (usuário, por volta das 14:30). A 27.4 ficou pulada, e a pasta `/Users/thiagosouza/remix-llm-backup-python/` não foi criada. A remoção foi direta, por pasta, com `git rm` e um commit local por pasta. Desfazer é `git revert` (seção 11). Os arquivos não rastreados do Python podiam ser apagados, listados antes aqui (seção 6).
- **Trava de build** (outra linha de trabalho, a UI em `/Users/thiagosouza/remix-llm-ui`, por volta das 14:47). Seção 12.

## 1. Resumo

| Item | Resultado | Commit |
|---|---|---|
| 27.2 | conferida: referências, pesos, tag e ABX em ordem; pendentes 25.9 e 26 (Guess), 27.3 e 27.4 | — |
| 27.3 | pendente: é do usuário e espera a integração da UI | — |
| 27.4 | pulada pelo usuário: sem cópia | — |
| preparo | uma mensagem de teste mandava rodar um script de `scripts/`; agora aponta a cópia e o commit | `e0c0ac7` |
| 28.1 | `remixer/` (20 arquivos), `scripts/` (22) e `tests/` (7) saíram | `49af07c`, `f514199`, `9591767` |
| 28.2 | `pyproject.toml`, `requirements.txt` e `uv.lock` saíram; `remix_llm.egg-info/` foi para o Lixo | `31f7a11` |
| 28.3 | `.venv/`, `.pytest_cache/`, `.ruff_cache/`, os `__pycache__/` e dois `.DS_Store` foram para o Lixo (27.004 arquivos e links; 27.010 com o `egg-info`) | — |
| 28.4 | seção do Python fora do `.gitignore` | `cda4b33` |
| 28.5 | README novo em pt-BR, sem Python | `cbe2edf` |
| 29 | clone limpo sem Python: build do zero e suíte inteira verdes, uma vez: motor 233, núcleo 193, 0 falhas | — |
| Itens protegidos | `.stems/`, pasta do app, `exemplos/` e `.env` iguais aos de antes | — |

## 2. 27.2: conferência do critério para apagar o Python

Só leitura, das 14:26 às 14:36. Os SHA-256 foram conferidos com `shasum -a 256` contra cada `manifesto.json` (log: `272-manifestos.log`).

| Item do critério | Como conferi | Resultado |
|---|---|---|
| Checkpoints 3, 8, 12, 17, 20 e 24 | `tasks.md` | `[x]` |
| Checkpoint 26 (Fase 6) | `tasks.md` e os `sessao.json` | `[~]`: falta o ABX de Guess da 25.9 (abaixo) |
| Tabela da 27.1 | `RASTREIO-PYTEST.md` contra os `def test_` de `tests/test_*.py` | 67 linhas com os mesmos 67 nomes: 35 iguais, 19 novos, 8 por paridade, 5 não se aplicam |
| Referências locais em `.stems/referencias/` | os 6 manifestos (`manifesto-local.json`, `gui/` e 4 em `qualidade/`) | 308 arquivos conferem, 0 com problema. Dos 316 arquivos da pasta, só os 2 de `pesos/` e os 6 manifestos ficam fora dos manifestos |
| Pesos com hash | SHA-256 dos dois `ggml-model-htdemucs-4s-f16.bin` | o baixado (`~/Library/Application Support/RemixStudio/Modelos/`) e o gerado na 2.10 (`.stems/referencias/pesos/`) têm 83.994.361 bytes e `72b17c42…0064`, o hash fixado no `GerenciadorDePesos.swift` e no `Vendor/VENDOR.md` |
| Tag `python-referencia` | `git show` e `git ls-tree` | aponta para `456e01b` (Fase 1), com `remixer/` (20 arquivos), `tests/` (7), `scripts/captura/` (13), `macos/RemixStudio/Tests/Referencias/` (160), `pyproject.toml`, `requirements.txt` e `uv.lock`. **Só existe neste clone**: o `origin` não tem nenhuma tag (`git ls-remote`) |
| Python depois da tag | `git diff python-referencia HEAD` | 10 arquivos de `scripts/` mudaram ou nasceram depois da tag (944 linhas). Eles ficam no histórico; o último commit com todo o Python é o `e0c0ac7` |
| ABX 16.5 (Fase 3) | `tasks.md` | `[x]`: Guess 5/6, p = 0,1094; Hot & Sexy 3/6, p = 0,6562 |
| ABX 19.11 (Fase 4) | `tasks.md` | `[x]`: Guess 3/6, p = 0,6562; Hot & Sexy 5/6, p = 0,1094 |
| ABX 25.9 (Fase 6) | `sessao.json` de cada sessão, só leitura | Hot & Sexy respondidas (8 de 8): `3955B446` 3/6, p = 0,656, e `43B585A4` 4/6, p = 0,344 (contas da R6a). **Guess sem resposta**: `68CB9DFE` e `70DED7C5`, 0 de 8, não reveladas. Os 4 WAV de cada uma estão na pasta da sessão |
| Linha de base de qualidade | manifestos de `qualidade/` | `entradas-2026-11-30` 14, `linha-de-base-v1-2026-11-30` 8 e `triagem-2026-11-28` 39: todos conferem |
| Planos e renders do Python sem sirene (25.8) | `qualidade/sem-sirene-2026-11-29/manifesto.json` | os 4 arquivos de Guess e de Hot & Sexy conferem |
| Pasta das sessões A/B | `~/Library/Application Support/RemixStudio/AB/` | 11 sessões |

### O que estava pendente quando a remoção começou

- 25.9 e 26: as duas sessões de Guess da Fase 6 não têm resposta. Elas não dependem do Python: os WAV já estão nas pastas das sessões, e os renders do Python sem sirene ficam em `.stems/referencias/qualidade/sem-sirene-2026-11-29/`.
- 27.3: a conferência do inventário no app é do usuário.
- 27.4: pulada pelo usuário.

O texto da 27.2 diz que nenhuma remoção começa com item pendente. O usuário autorizou remover o Python por completo em 01/12 (decisão do conductor no item), com essas pendências. A remoção seguiu.

## 3. 27.3 e 27.4

- 27.3: fica `[~]`. Testar o app por clique é do usuário e espera a integração da UI do editor. Nada foi pedido a ele.
- 27.4: fica `[~]`, pulada pelo usuário. Nenhuma cópia foi feita. O que saiu do git volta pelos commits (seção 11). `.stems/`, os pesos e `AB/` não foram tocados.

## 4. Prova por grep antes de cada remoção

O script `.build/tmp/fase7/prova-grep.sh <alvo>` só lê `macos/RemixStudio/` (`Sources`, `Tests` e `Package.swift`, sem `Vendor/` e sem `.build/`). Ele sai com 1 se achar uso de verdade:

- (a) processo filho: `Process(`, `NSTask`, `executableURL`, `posix_spawn`, `popen`, `system(`, `exec*`, `fork(`;
- (b) Python em linha de código: `python3`, `/usr/bin/env`, `.venv`, `uv run`, `pytest`, `site-packages` ou um nome de arquivo `.py`;
- (c) o alvo em linha de código: `remixer/`, `scripts/` ou `tests/`, ou, na raiz, `pyproject`, `requirements.txt`, `uv.lock` e `egg-info`.

Comentários (inteiros ou no fim da linha) não contam. Títulos de teste (`@Test`, `@Suite`) e a conferência da cópia do script em `.stems/` (B7) citam nomes `.py`, mas não os usam: o script lista essas 8 linhas à parte.

No ensaio das 14:35, o script achou um uso: a mensagem `Ausente` de `Tests/RemixMotorTests/Suporte/Triagem.swift` mandava rodar `scripts/captura/copiar_entradas_da_triagem.py`. O commit `e0c0ac7` trocou o texto: agora aponta a cópia em `.stems/` e o commit `043392b`. O `EntradasDaTriagemTests` passou depois (`teste-triagem-msg.log`).

| Alvo | Hora | HEAD | (a) | (b) | (c) | Menções em comentários | Em dados e documentos | Log |
|---|---|---|---|---|---|---|---|---|
| `remixer/` | 14:38:56 | `e0c0ac7` | 0 | 0 | 0 | 25 | `ORIGEM.md` 1, `manifesto.json` 1 | `prova-remixer.log` |
| `scripts/` | 14:39:30 | `49af07c` | 0 | 0 | 0 | 6 | `manifesto.json` 12 | `prova-scripts.log` |
| `tests/` | 14:39:47 | `f514199` | 0 | 0 | 0 | 5 | `RASTREIO-PYTEST.md` 8, `manifesto.json` 1 | `prova-tests.log` |
| raiz | 14:40:25 | `9591767` | 0 | 0 | 0 | 0 | 0 | `prova-raiz.log` |

As menções que ficam dizem de onde veio cada porta (por exemplo "Porta de `remixer/sintese.py`") ou de onde veio cada fixture (o campo `origem` do manifesto). São registro, não uso. No fim, os 4 alvos passaram de novo no `HEAD` (`final-prova-*.log`).

## 5. Remoções

Para cada pasta: o grep da seção 4, `git rm` só dos arquivos rastreados, `swift build` e os testes da área, e só então o commit.

| Passo | O que saiu | Tamanho | Testes da área (todos rodaram, 0 pulados) | Commit |
|---|---|---|---|---|
| 28.1 | `remixer/` | 20 arquivos, 6.198 linhas | `EstudioTests`, `LoopGeminiTests`, `SchemaTests`, `RastreioPytestTests`: 31 | `49af07c` |
| 28.1 | `scripts/` | 22 arquivos, 3.965 linhas | `EntradasDaTriagemTests`, `ReferenciasTests`, `ReferenciasLocaisTests`, `PCG64Tests`: 16 | `f514199` |
| 28.1 | `tests/` | 7 arquivos, 1.672 linhas | `RastreioPytestTests`, `RastreioPytestMotorTests`: 17 | `9591767` |
| 28.2 | `pyproject.toml`, `requirements.txt`, `uv.lock` | 3 arquivos, 5.536 linhas | `ReferenciasTests`, `VendorTests`: 9 | `31f7a11` |
| 28.2 | `remix_llm.egg-info/` (não rastreado) | 6 arquivos | — | Lixo |
| 28.3 | `.venv/`, caches, `__pycache__/` (não rastreados) | 27.004 arquivos e links | — | Lixo |
| 28.4 | seção do Python do `.gitignore` | 26 linhas tiradas, 1 trocada | `swift build` | `cda4b33` |
| 28.5 | `README.md` | 142 linhas novas, 150 tiradas | `swift build` | `cbe2edf` |

Por que esses testes: os 4 do `remixer/` liam ou copiavam arquivos de lá (a GUI web, os prompts, o schema) ou portaram os pytest; os 4 do `scripts/` conferem as fixtures e a cópia do script da triagem; os 2 do `tests/` são os portes da 27.1. Os logs são `area-*.log` e `build-*.log`.

## 6. Arquivos não rastreados do Python (listados antes de apagar)

Listados às 14:34 e escritos neste relatório às 14:37, antes de qualquer remoção (a primeira foi às 14:39). A lista completa, arquivo por arquivo, está em `.build/tmp/fase7/nao-rastreados.txt` (27.010 linhas).

| Caminho | Arquivos e links | Pastas | Tamanho | O que é |
|---|---|---|---|---|
| `.venv/` | 26.945 | 2.445 | 1,2 GB | ambiente do uv 0.12.23, CPython 3.11. O `bin/python` é um link para `~/.local/share/uv/python/cpython-3.11-macos-aarch64-none/` (fora do repositório, não mexi) |
| `.pytest_cache/` | 5 | 3 | 24 KB | cache do pytest |
| `.ruff_cache/` | 8 | 2 | 32 KB | cache do ruff |
| `remix_llm.egg-info/` | 6 | 1 | 36 KB | metadados do pacote instalado em modo editável |
| `remixer/__pycache__/` | 14 | 1 | 372 KB | bytecode |
| `remixer/planejamento/__pycache__/` | 5 | 1 | 64 KB | bytecode |
| `scripts/__pycache__/` | 1 | 1 | 12 KB | bytecode |
| `scripts/captura/__pycache__/` | 16 | 1 | 320 KB | bytecode |
| `tests/__pycache__/` | 8 | 1 | 396 KB | bytecode |
| `remixer/.DS_Store`, `scripts/.DS_Store` | 2 | — | 6 KB cada | dados do Finder; saíram para as pastas ficarem vazias |

Como saíram, às 14:41: sem `rm -rf` (a política bloqueia) e sem apagar arquivo por arquivo. Cada item foi **movido para o Lixo**, em `~/.Trash/remix-llm-python-2026-12-01/`, com os mesmos caminhos. Depois, `rmdir` tirou as pastas vazias (`remixer/planejamento`, `remixer`, `scripts/captura`, `scripts`, `tests`). A lista do Lixo é igual à lista acima (`no-lixo.txt`, 27.010 linhas). Esvaziar o Lixo libera os 1,2 GB.

Ficam, de propósito:

- Os 8 `.py` dentro de `.stems/referencias/qualidade/` (7 da triagem e a cópia do B7): são registro, e `.stems/` não se mexe.
- O Python do uv em `~/.local/share/uv/python/`: fica fora do repositório e pode servir a outros projetos. Se não servir: `uv python uninstall 3.11`.

## 7. `.gitignore`

Antes de gravar, conferi que nenhuma das 20 regras do Python ainda escondia algum arquivo fora de `.build/` e `.stems/` (`git ls-files --others --ignored`). Depois, `git check-ignore` confirmou que continuam ignorados `.stems/`, `*.wav`, `*.mp3`, `*.th`, `.env`, `.env.local`, `.claude/settings.local.json`, `.build/` e `.swiftpm/`, e que `.env.example` não é ignorado. Diff do `cda4b33` (`gitignore.diff`):

```diff
--- a/.gitignore
+++ b/.gitignore
@@ -1,29 +1,3 @@
-# --- Python ---
-__pycache__/
-*.py[cod]
-*$py.class
-*.so
-*.egg-info/
-.eggs/
-build/
-dist/
-pip-wheel-metadata/
-
-# Ambientes virtuais
-.venv/
-venv/
-env/
-
-# Ferramentas de teste / lint / tipos
-.pytest_cache/
-.ruff_cache/
-.mypy_cache/
-.coverage
-.coverage.*
-htmlcov/
-.tox/
-.ipynb_checkpoints/
-
 # --- Projeto: cache de stems, análises, sessões/jobs da GUI e modelos ---
 .stems/
 /teste/
@@ -41,7 +15,7 @@ htmlcov/
 *.pth
 *.th
 
-# MIDI gerado na raiz pelo CLI (exemplos em subpastas continuam versionáveis)
+# MIDI solto na raiz (exemplos em subpastas continuam versionáveis)
 /*.mid
 /*.midi
```

## 8. README

`README.md` (commit `cbe2edf`), em pt-BR, sem instrução de Python:

- o app e o caminho da música até o remix;
- requisitos, e `swift build`, `swift test` e `swift run RemixStudio` em `macos/RemixStudio`, com a nota do `--disable-sandbox`;
- as referências dos testes e as 5 variáveis que ligam suítes extras;
- como usar (menus e Ajustes, conferidos no código das telas);
- onde ficam projetos, sessões A/B, pesos, caches e a chave, e as variáveis `REMIX_ESTUDIO_RAIZ` e `REMIX_AB_RAIZ`;
- o formato do plano, os estilos e os exemplos (vieram do README antigo, sem os nomes do Python);
- a estrutura das pastas;
- a tag `python-referencia` para recriar o ambiente antigo pelo `uv.lock` (`git worktree add` e `uv sync`), e o commit `e0c0ac7` com a última versão do Python;
- as licenças (Rubber Band GPL-2.0-or-later, pedalboard GPL-3.0, JUCE AGPLv3, resultado GPL, mais as de `Vendor/`) e o uso pessoal sem App Sandbox nem hardened runtime (requisitos 54.1 e 54.2).

## 9. Checkpoint 29: clone limpo e suíte inteira

- Clone: `git clone` local do `cbe2edf` em `.build/tmp/fase7/clone-limpo`. 1.332 arquivos rastreados, nenhum `.py`, sem `pyproject.toml`, `requirements.txt`, `uv.lock`, `.venv` nem `__pycache__`. Na raiz: `.gitignore`, `.kiro`, `README.md`, `docs`, `exemplos` e `macos`.
- Dados locais: o `.stems/` do repositório entrou no clone por um link, para rodarem as mesmas suítes de referências locais do repositório. Sem ele, essas suítes ficam desligadas pelo `.enabled(if: Referencias.locaisDisponiveis)`. Esse caso não rodei, para não rodar a suíte duas vezes.
- Build do zero: `swift build --disable-sandbox`, das 14:46:21 às 14:47:00 (35,5 s), 0 erros. Os 3 avisos são antigos: 2 do Eigen e 1 `var` que podia ser `let` em `Decodificador.swift`. O pacote dos testes veio do cache do SwiftPM.
- Suíte inteira, uma vez, depois de todo o código: `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp swift test --disable-sandbox`, das 14:47:00 às 15:00:20. Antes, `memory_pressure` dava 56% livre, e nenhum outro `swift` rodava. Log: `.build/tmp/fase7/suite.log`.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 233 | 59 | 575,0 s | 0 |
| `RemixCoreTests` | 193 | 39 | 206,0 s | 0 |

- Rodaram de verdade 409 testes, os mesmos números da R6a. Os 17 pulados são todos das 6 suítes ligadas por variável: `REMIX_AUDICAO`, `REMIX_TESTES_LENTOS` (2), `REMIX_MEDIR`, `REMIX_TESTE_GEMINI` e `REMIX_Q1_PARTE2`.
- As suítes de referências locais rodaram e passaram, entre elas "Referências locais", "Entradas da triagem", "Paridade do render com o Python (músicas reais)", "Decodificação: MP3 reais" e "Chave de cache contra músicas reais locais", e o teste dos chips da GUI.
- Depois, tirei o link `.stems` do clone (só o link, com `rm -f`) e movi o clone para `~/.Trash/remix-llm-clone-limpo-fase7` (610 MB). `.stems/` continuou com os 337 arquivos.

## 10. Itens protegidos

Antes de qualquer mudança (14:32) e depois da suíte (15:00), gravei o SHA-256 de cada arquivo e comparei as listas (`antes-*` e `depois-*`). Do `.env`, só tamanho, data e inode, sem ler o conteúdo.

| Item | Antes e depois |
|---|---|
| `.stems/` (referências, pesos, triagem, jobs e sessões da GUI antiga) | 337 arquivos, iguais |
| `~/Library/Application Support/RemixStudio/` (projetos, sessões A/B, pesos) | 167 arquivos, iguais |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | 68 bytes, mesma data (27/11 21:49:52) e mesmo inode |
| `.kiro/` e `macos/` | nada apagado; mudaram só `tasks.md`, este relatório e a mensagem do `e0c0ac7` |
| Arquivos da UI (`Sources/*/Editor/`, `Tests/RemixCoreTests/Editor*Tests.swift`, `.kiro/specs/editor-de-remix/`) | não editei |

## 11. Como desfazer

Os commits da Fase 7, do mais novo para o mais velho:

| Commit | O que fez |
|---|---|
| `cbe2edf` | README novo (28.5) |
| `cda4b33` | seção do Python fora do `.gitignore` (28.4) |
| `31f7a11` | `pyproject.toml`, `requirements.txt` e `uv.lock` fora (28.2) |
| `9591767` | `tests/` fora (28.1) |
| `f514199` | `scripts/` fora (28.1) |
| `49af07c` | `remixer/` fora (28.1) |
| `e0c0ac7` | texto da mensagem `Ausente` da triagem (preparo) |

Comandos, em `/Users/thiagosouza/remix-llm`:

```bash
# tudo de volta, do mais novo para o mais velho
git revert --no-edit cbe2edf cda4b33 31f7a11 9591767 f514199 49af07c e0c0ac7

# ou só uma pasta, por exemplo remixer/
git revert --no-edit 49af07c

# a .venv e os caches, do Lixo (antes de esvaziá-lo)
mv ~/.Trash/remix-llm-python-2026-12-01/.venv ~/.Trash/remix-llm-python-2026-12-01/.pytest_cache ~/.Trash/remix-llm-python-2026-12-01/.ruff_cache ~/.Trash/remix-llm-python-2026-12-01/remix_llm.egg-info /Users/thiagosouza/remix-llm/

# ou uma .venv nova, depois de voltar o uv.lock
uv sync
```

O commit do `tasks.md` e deste relatório vem por último e não precisa sair para o Python voltar.

## 12. Trava de build e a UI

- Regra nova das 14:47: antes de `swift build`, `swift test` ou `swift run`, criar `/Users/thiagosouza/.remix-llm-compilando` e gravar o dono.
- Meus builds das 14:38 às 14:46 vieram antes da regra. Peguei a trava às 14:47:12, logo depois de a suíte começar, com o dono "R7 Fase 7 (item `it_aa747317`)". Soltei às 15:00:34, quando a suíte acabou, com `rm -f` do `dono` e `rmdir` da pasta. Depois disso não compilei mais.
- Não mexi nos arquivos da UI nem em `JanelaPrincipalView.swift`, `RemixStudioApp.swift` e `Tema.swift`.

## 13. Fora do escopo e riscos

- Não fiz: escutas (Guess da 25.9), a 27.3, a cópia da 27.4, nada em `.stems/`, nos pesos, nos projetos, nas sessões A/B, no `.env` nem nos arquivos da UI. Nenhum push.
- Risco: a tag `python-referencia` só existe neste clone. Se o `.git` local se perder, o Python da Fase 1 ainda está no `origin/main` (`023cf32`), mas a tag não. Para enviá-la: `git push origin python-referencia` (o push é do usuário).
- Risco: o Lixo guarda a `.venv` (1,2 GB) e o clone (610 MB) até ser esvaziado. Depois disso, a `.venv` só volta pelo `uv sync` na tag.
- Seguem abertos: 25.9 e 26 (as sessões de Guess) e 27.3 e 27.4. A 27 fica `[ ]`.
- Ficam menções ao Python que são registro: comentários de procedência em `macos/` (25 de `remixer/`, 6 de `scripts/` e 5 de `tests/`), o campo `origem` do manifesto das fixtures, `.kiro/` (specs e relatórios) e `docs/` (por exemplo, `decisoes-limiares.md` cita `remixer/analise.py`).
- O caso do clone sem nenhum `.stems/` não rodou; ele depende dos `.enabled(if:)` que já existem.
