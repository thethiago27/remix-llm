#!/bin/sh
# trava-build.sh: um build, teste ou app por vez nas duas linhas do remix-llm (R1-B2 da revisão da spec do editor).
#
# Uso, sempre em segundo plano, esperando o arquivo do código de saída:
#
#   TRAVA_CHAT=<id da chat> TRAVA_CODIGO=<arquivo do código> \
#     nohup /Users/thiagosouza/remix-llm-ui/.kiro/specs/editor-de-remix/trava-build.sh <comando> [args...] > <log> 2>&1 &
#
# Variáveis:
#   TRAVA_DIR       pasta da trava (padrão /Users/thiagosouza/.remix-llm-compilando)
#   TRAVA_CHAT      quem pega a trava (obrigatório)
#   TRAVA_CODIGO    arquivo do código de saída (obrigatório); ele só aparece depois de a trava ser solta
#   TRAVA_PASSO_S   espera entre tentativas, em segundos (padrão 120)
#   TRAVA_LIMITE_S  espera máxima pela trava, em segundos (padrão 3600)
#   TRAVA_GRACA_S   espera antes de ler de novo um dono sem PID, em segundos (padrão 5)
#
# Códigos de saída, também gravados em TRAVA_CODIGO:
#   o do comando  o comando rodou com a trava, e a trava foi solta
#   130 e 143     o script recebeu INT ou TERM: parou o comando e soltou a trava
#   90            a trava ficou ocupada além de TRAVA_LIMITE_S: o agente reporta blocked
#   91            a trava tem dono sem PID ou com PID morto: nada é apagado; o agente reporta question
#   92            uso errado: falta TRAVA_CHAT, TRAVA_CODIGO ou o comando
#   93            pegou a trava, mas não gravou o dono; a trava foi solta
#
# O script nunca apaga uma trava que não pegou. Um SIGKILL não roda o trap: a trava fica com o PID morto,
# e a próxima chamada sai com 91.

set -u

TRAVA_DIR=${TRAVA_DIR:-/Users/thiagosouza/.remix-llm-compilando}
PASSO=${TRAVA_PASSO_S:-120}
LIMITE=${TRAVA_LIMITE_S:-3600}
GRACA=${TRAVA_GRACA_S:-5}
DONO="$TRAVA_DIR/dono"
peguei=0
filho=""
codigo=""

agora() { date '+%Y-%m-%d %H:%M:%S %z'; }
log() { printf '[trava %s] %s\n' "$(agora)" "$*"; }

gravar_codigo() {
    [ -n "${TRAVA_CODIGO:-}" ] || return 0
    temporario="$TRAVA_CODIGO.tmp.$$"
    printf '%s\n' "$1" > "$temporario" && mv -f "$temporario" "$TRAVA_CODIGO"
}

soltar() {
    [ "$peguei" -eq 1 ] || return 0
    peguei=0
    rm -f "$DONO"
    if rmdir "$TRAVA_DIR" 2>/dev/null; then log "trava solta"; else log "não consegui soltar $TRAVA_DIR"; fi
}

ao_sair() {
    estado=$?
    [ -n "$codigo" ] || codigo=$estado
    soltar
    gravar_codigo "$codigo"
}

ao_sinal() {
    log "recebi $1"
    if [ -n "$filho" ]; then
        kill -TERM "$filho" 2>/dev/null
        wait "$filho" 2>/dev/null
    fi
    codigo=$((128 + $2))
    exit "$codigo"
}

trap ao_sair EXIT
trap 'ao_sinal INT 2' INT
trap 'ao_sinal TERM 15' TERM

pid_do_dono() { sed -n 's/^pid: \([0-9][0-9]*\)$/\1/p' "$DONO" 2>/dev/null | head -n 1; }

# Vivo, a não ser que o sistema diga "no such process". Sem permissão para sinalizar (outro usuário, sandbox) conta como vivo:
# na dúvida, espera. O `ps` não serve aqui porque o sandbox dos agentes o bloqueia.
pid_vivo() {
    kill -0 "$1" 2>/dev/null && return 0
    if kill -0 "$1" 2>&1 | grep -qi "no such process"; then return 1; fi
    return 0
}

if [ -z "${TRAVA_CHAT:-}" ] || [ -z "${TRAVA_CODIGO:-}" ] || [ "$#" -eq 0 ]; then
    log "uso: TRAVA_CHAT=<chat> TRAVA_CODIGO=<arquivo> trava-build.sh <comando> [args...]"
    codigo=92
    exit 92
fi
rm -f "$TRAVA_CODIGO"

esperado=0
while :; do
    if mkdir "$TRAVA_DIR" 2>/dev/null; then
        peguei=1
        if printf 'chat: %s\npid: %s\nhora: %s\ncomando: %s\n' "$TRAVA_CHAT" "$$" "$(agora)" "$*" > "$DONO"; then
            log "trava pega por $TRAVA_CHAT (pid $$)"
            break
        fi
        log "não consegui gravar $DONO"
        codigo=93
        exit 93
    fi
    pid=$(pid_do_dono)
    if [ -z "$pid" ]; then
        sleep "$GRACA"  # o dono pode estar entre o mkdir e a gravação do arquivo
        [ -d "$TRAVA_DIR" ] || continue
        pid=$(pid_do_dono)
    fi
    if [ -z "$pid" ]; then
        log "trava ocupada sem PID em $DONO; não apago nada"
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

"$@" &
filho=$!
log "rodando (pid $filho): $*"
wait "$filho"
codigo=$?
filho=""
log "o comando terminou com $codigo"
exit "$codigo"
