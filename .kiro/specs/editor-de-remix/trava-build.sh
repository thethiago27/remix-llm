#!/bin/sh
# trava-build.sh: um build, teste ou app por vez nas duas linhas do remix-llm (R1-B2 e R2 da revisão da spec do editor).
#
# A cópia de uso fica fora dos worktrees, em /Users/thiagosouza/.remix-llm-trava/trava-build.sh. Esta, em
# .kiro/specs/editor-de-remix/, é a fonte no git. Mudar o script é decisão do condutor.
#
# Uso, sempre em segundo plano, guardando o PID ($!) e esperando o arquivo do código de saída:
#
#   TRAVA_CHAT=<id da chat> TRAVA_CODIGO=<arquivo do código> \
#     nohup /Users/thiagosouza/.remix-llm-trava/trava-build.sh <comando> [args...] > <log> 2>&1 &
#
# Variáveis:
#   TRAVA_DIR       pasta da trava (padrão /Users/thiagosouza/.remix-llm-compilando)
#   TRAVA_CHAT      quem pega a trava (obrigatório)
#   TRAVA_CODIGO    arquivo do código de saída (obrigatório; a pasta dele tem de existir); ele só aparece depois de a trava ser solta
#   TRAVA_PASSO_S   espera entre tentativas, em segundos (padrão 120)
#   TRAVA_LIMITE_S  espera máxima pela trava, em segundos (padrão 3600)
#   TRAVA_GRACA_S   espera antes de tentar de novo um mkdir que falhou ou de ler de novo um dono sem PID (padrão 5)
#
# O dono da trava é o arquivo <TRAVA_DIR>/dono, com as linhas "chat: ...", "pid: <PID de quem segura a trava>", "hora: ..." e "comando: ...".
#
# Códigos de saída, também gravados em TRAVA_CODIGO:
#   o do comando  o comando rodou com a trava, e a trava foi solta
#   143           o script recebeu TERM: mandou INT (até 5 s), TERM (até 10 s) e KILL ao grupo do comando, nessa ordem, e soltou a
#                 trava; um comando que morreu sozinho por TERM também dá 143, e o log separa os dois ("recebi TERM")
#   130           o script recebeu INT; só em primeiro plano, porque em segundo plano o sh herda o INT ignorado (regra do POSIX)
#   90            a trava ficou ocupada além de TRAVA_LIMITE_S: o agente reporta blocked
#   91            a trava tem dono sem PID ou com PID morto: nada é apagado; o agente reporta question
#   92            uso errado: falta TRAVA_CHAT, TRAVA_CODIGO ou o comando, ou a pasta de TRAVA_CODIGO não existe
#   93            pegou a trava, mas não gravou o dono; a trava foi solta
#   94            não consegue criar a trava (permissão, pasta-mãe que falta ou arquivo no lugar); o erro do mkdir vai no log
#
# O script nunca apaga uma trava que não é dele: ele só solta a trava se o dono ainda tem o PID dele. Um SIGKILL não roda o
# trap: a trava fica com o PID morto e nenhum código é gravado; a próxima chamada sai com 91, e o agente, que guardou o PID,
# trata "sem código e PID morto" como o 91.

set -u

TRAVA_DIR=${TRAVA_DIR:-/Users/thiagosouza/.remix-llm-compilando}
PASSO=${TRAVA_PASSO_S:-120}
LIMITE=${TRAVA_LIMITE_S:-3600}
GRACA=${TRAVA_GRACA_S:-5}
DONO="$TRAVA_DIR/dono"
peguei=0
filho=""
grupo=""
codigo=""
erro_mkdir=""

agora() { date '+%Y-%m-%d %H:%M:%S %z'; }
log() { printf '[trava %s] %s\n' "$(agora)" "$*"; }

pid_do_dono() { sed -n 's/^pid: \([0-9][0-9]*\)$/\1/p' "$DONO" 2>/dev/null | head -n 1; }

# Vivo, a não ser que o sistema diga "no such process". Sem permissão para sinalizar (outro usuário, sandbox) conta como vivo:
# na dúvida, espera. O `ps` não serve aqui porque o sandbox dos agentes o bloqueia.
pid_vivo() {
    kill -0 "$1" 2>/dev/null && return 0
    if kill -0 "$1" 2>&1 | grep -qi "no such process"; then return 1; fi
    return 0
}

gravar_codigo() {
    [ -n "${TRAVA_CODIGO:-}" ] || return 0
    [ -d "$(dirname "$TRAVA_CODIGO")" ] || return 0
    temporario="$TRAVA_CODIGO.tmp.$$"
    printf '%s\n' "$1" > "$temporario" && mv -f "$temporario" "$TRAVA_CODIGO"
}

soltar() {
    [ "$peguei" -eq 1 ] || return 0
    peguei=0
    if [ "$(pid_do_dono)" = "$$" ]; then
        rm -f "$DONO"
        if rmdir "$TRAVA_DIR" 2>/dev/null; then log "trava solta"; else log "não consegui soltar $TRAVA_DIR"; fi
    else
        log "a trava não é mais minha (o dono mudou ou sumiu); não mexo nela"
    fi
}

# Espera o grupo do comando esvaziar por até $1 s. No macOS, um zumbi não conta no `kill -0`, então o filho que já morreu e
# ainda não teve `wait` não segura a espera.
grupo_vazio_em() {
    n=0
    while kill -0 -- "-$grupo" 2>/dev/null && [ "$n" -lt "$1" ]; do sleep 1; n=$((n + 1)); done
    ! kill -0 -- "-$grupo" 2>/dev/null
}

# Cancelamento em três passos (R3-I1, R3-I2): INT ao grupo e espera de até 5 s; TERM e espera de até 10 s; KILL. Só no fim o
# `wait` do filho, para um comando que ignora o TERM não segurar a espera. Em segundo plano o comando herda o INT ignorado
# (casos 3, 9 e 14 do teste): só para com ele quem instala o próprio tratador de INT, como o SwiftPM costuma fazer para parar os
# próprios filhos, mesmo os de outro grupo (não conferido). Risco que sobra: um neto noutro grupo que ignora o INT pode seguir vivo.
parar_grupo() {
    [ -n "$grupo" ] || return 0
    kill -INT -- "-$grupo" 2>/dev/null
    if ! grupo_vazio_em 5; then
        log "o grupo $grupo não parou em 5 s com INT; mando TERM"
        kill -TERM -- "-$grupo" 2>/dev/null
        if ! grupo_vazio_em 10; then
            log "o grupo $grupo não parou em 10 s com TERM; mando KILL"
            kill -KILL -- "-$grupo" 2>/dev/null
        fi
    fi
    [ -n "$filho" ] && wait "$filho" 2>/dev/null
}

ao_sair() {
    estado=$?
    [ -n "$codigo" ] || codigo=$estado
    soltar
    gravar_codigo "$codigo"
}

ao_sinal() {
    log "recebi $1"
    if [ -n "$grupo" ]; then
        parar_grupo
    elif [ -n "$filho" ]; then
        kill -TERM "$filho" 2>/dev/null
        wait "$filho" 2>/dev/null
    fi
    codigo=$((128 + $2))
    exit "$codigo"
}

trap ao_sair EXIT
trap 'ao_sinal INT 2' INT
trap 'ao_sinal TERM 15' TERM

tentar_mkdir() { erro_mkdir=$(mkdir "$TRAVA_DIR" 2>&1); }

pegar() {
    peguei=1
    if printf 'chat: %s\npid: %s\nhora: %s\ncomando: %s\n' "$TRAVA_CHAT" "$$" "$(agora)" "$*" > "$DONO"; then
        log "trava pega por $TRAVA_CHAT (pid $$)"
        return 0
    fi
    log "não consegui gravar $DONO"
    peguei=0
    rm -f "$DONO"
    rmdir "$TRAVA_DIR" 2>/dev/null
    codigo=93
    exit 93
}

if [ -z "${TRAVA_CHAT:-}" ] || [ -z "${TRAVA_CODIGO:-}" ] || [ "$#" -eq 0 ]; then
    log "uso: TRAVA_CHAT=<chat> TRAVA_CODIGO=<arquivo> trava-build.sh <comando> [args...]"
    codigo=92
    exit 92
fi
if [ ! -d "$(dirname "$TRAVA_CODIGO")" ]; then
    log "a pasta de TRAVA_CODIGO não existe: $(dirname "$TRAVA_CODIGO"); o comando não rodou"
    codigo=92
    exit 92
fi
rm -f "$TRAVA_CODIGO"

esperado=0
while :; do
    if tentar_mkdir; then pegar "$@"; break; fi
    if [ ! -d "$TRAVA_DIR" ]; then
        # o mkdir falhou e a pasta não existe: ou a trava acabou de ser solta, ou há outro motivo (permissão, pasta-mãe, arquivo)
        sleep "$GRACA"
        if tentar_mkdir; then pegar "$@"; break; fi
        if [ ! -d "$TRAVA_DIR" ]; then
            log "não consigo criar a trava $TRAVA_DIR: $erro_mkdir"
            codigo=94
            exit 94
        fi
    fi
    pid=$(pid_do_dono)
    if [ -z "$pid" ]; then
        sleep "$GRACA"  # o dono pode estar entre o mkdir e a gravação do arquivo
        [ -d "$TRAVA_DIR" ] || continue
        pid=$(pid_do_dono)
    fi
    if [ -z "$pid" ]; then
        log "trava ocupada sem PID em $DONO; não apago nada. Dono:"
        sed 's/^/  /' "$DONO" 2>/dev/null
        codigo=91
        exit 91
    fi
    if ! pid_vivo "$pid"; then
        log "trava ocupada pelo PID $pid, que não roda mais; não apago nada. Dono:"
        sed 's/^/  /' "$DONO" 2>/dev/null
        codigo=91
        exit 91
    fi
    if [ "$esperado" -ge "$LIMITE" ]; then
        log "trava ocupada há $esperado s, além do limite de $LIMITE s"
        codigo=90
        exit 90
    fi
    log "trava ocupada; espero $PASSO s (já esperei $esperado s). Dono:"
    sed 's/^/  /' "$DONO" 2>/dev/null
    sleep "$PASSO" &
    filho=$!
    wait "$filho"
    filho=""
    esperado=$((esperado + PASSO))
done

# o comando ganha um grupo de processos próprio (set -m), para o TERM chegar também aos netos (swift-build, compilador, testes)
set -m
"$@" &
filho=$!; grupo=$filho  # na mesma linha, para fechar a janela em que um TERM acharia o grupo vazio (R3-M1)
set +m
log "rodando (pid $filho): $*"
log "grupo de processos do comando: $grupo"
wait "$filho"
codigo=$?
filho=""
grupo=""
log "o comando terminou com $codigo"
exit "$codigo"
