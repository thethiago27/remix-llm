#!/bin/sh
# Teste do trava-build.sh com uma trava temporária e comandos simples (sem swift).
# Roda em /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/trava-teste/ e nunca toca na trava de verdade.
set -u

AQUI=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$AQUI/trava-build.sh"
BASE=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/trava-teste
mkdir -p "$BASE"
# códigos e logs de uma rodada anterior fariam o teste ler o resultado velho
rm -f "$BASE"/t*.codigo "$BASE"/t*.log
TRAVA_DIR="$BASE/trava"
TRAVA_CHAT="teste-da-trava"
export TRAVA_DIR TRAVA_CHAT
falhas=0

limpar_trava() { rm -f "$TRAVA_DIR/dono"; rmdir "$TRAVA_DIR" 2>/dev/null; return 0; }

esperar_codigo() {
    n=0
    while [ ! -f "$1" ] && [ "$n" -lt "$2" ]; do sleep 1; n=$((n + 1)); done
    if [ -f "$1" ]; then cat "$1"; else echo "sem-codigo"; fi
}

conferir() {
    if [ "$2" = "$3" ] && [ "$4" -eq 0 ]; then
        echo "OK    $1: código $3"
    else
        echo "FALHA $1: esperado $2, obtido $3, extra $4"
        falhas=$((falhas + 1))
    fi
}

# O filho morreu? O script grava "rodando (pid N)" no log. O `ps` e o `pgrep` são bloqueados no sandbox dos agentes.
filho_morto() {
    f=$(sed -n 's/.*rodando (pid \([0-9][0-9]*\)).*/\1/p' "$1" | head -n 1)
    [ -n "$f" ] && kill -0 "$f" 2>&1 | grep -qi "no such process"
}

# 1. sleep 2: roda, devolve 0 e solta a trava
limpar_trava
TRAVA_CODIGO="$BASE/t1.codigo" nohup "$SCRIPT" sleep 2 > "$BASE/t1.log" 2>&1 &
r=$(esperar_codigo "$BASE/t1.codigo" 20)
[ ! -d "$TRAVA_DIR" ]; conferir "1 sleep 2" 0 "$r" $?

# 2. false: devolve 1 e solta a trava
TRAVA_CODIGO="$BASE/t2.codigo" nohup "$SCRIPT" false > "$BASE/t2.log" 2>&1 &
r=$(esperar_codigo "$BASE/t2.codigo" 20)
[ ! -d "$TRAVA_DIR" ]; conferir "2 false" 1 "$r" $?

# 3. TERM no próprio script durante um sleep 37: para o filho, solta a trava e devolve 143
TRAVA_CODIGO="$BASE/t3.codigo" nohup "$SCRIPT" sleep 37 > "$BASE/t3.log" 2>&1 &
p=$!
sleep 2
kill -TERM "$p"
r=$(esperar_codigo "$BASE/t3.codigo" 20)
sleep 1
[ ! -d "$TRAVA_DIR" ] && filho_morto "$BASE/t3.log"; conferir "3 TERM no script (o filho sleep 37 também parou)" 143 "$r" $?

# 4. trava ocupada com PID morto: sai com 91 e não apaga nada
limpar_trava
mkdir "$TRAVA_DIR"
morto=99999
until kill -0 "$morto" 2>&1 | grep -qi "no such process"; do morto=$((morto - 1)); done
printf 'chat: outra\npid: %s\nhora: 2026-12-01\ncomando: swift test\n' "$morto" > "$TRAVA_DIR/dono"
antes=$(cat "$TRAVA_DIR/dono")
TRAVA_CODIGO="$BASE/t4.codigo" TRAVA_GRACA_S=1 nohup "$SCRIPT" sleep 1 > "$BASE/t4.log" 2>&1 &
r=$(esperar_codigo "$BASE/t4.codigo" 20)
[ -d "$TRAVA_DIR" ] && [ "$(cat "$TRAVA_DIR/dono")" = "$antes" ]; conferir "4 PID morto ($morto)" 91 "$r" $?
limpar_trava

# 5. trava ocupada sem dono (sem PID): espera a graça, sai com 91 e não apaga nada
mkdir "$TRAVA_DIR"
TRAVA_CODIGO="$BASE/t5.codigo" TRAVA_GRACA_S=1 nohup "$SCRIPT" sleep 1 > "$BASE/t5.log" 2>&1 &
r=$(esperar_codigo "$BASE/t5.codigo" 20)
[ -d "$TRAVA_DIR" ] && [ ! -f "$TRAVA_DIR/dono" ]; conferir "5 sem PID" 91 "$r" $?
limpar_trava

# 6. trava ocupada por um PID vivo além do limite: sai com 90, mostra o dono a cada passo e não apaga nada
sleep 41 &
vivo=$!
mkdir "$TRAVA_DIR"
printf 'chat: outra\npid: %s\nhora: 2026-12-01\ncomando: swift test\n' "$vivo" > "$TRAVA_DIR/dono"
TRAVA_CODIGO="$BASE/t6.codigo" TRAVA_PASSO_S=1 TRAVA_LIMITE_S=3 nohup "$SCRIPT" sleep 1 > "$BASE/t6.log" 2>&1 &
r=$(esperar_codigo "$BASE/t6.codigo" 20)
passos=$(grep -c "Dono:" "$BASE/t6.log")
[ -d "$TRAVA_DIR" ] && [ "$passos" -ge 3 ]; conferir "6 ocupada além do limite ($passos esperas)" 90 "$r" $?
kill "$vivo" 2>/dev/null
limpar_trava

# 7. trava ocupada que se solta: espera, pega, roda e devolve 0
sleep 43 &
vivo=$!
mkdir "$TRAVA_DIR"
printf 'chat: outra\npid: %s\nhora: 2026-12-01\ncomando: swift build\n' "$vivo" > "$TRAVA_DIR/dono"
TRAVA_CODIGO="$BASE/t7.codigo" TRAVA_PASSO_S=1 TRAVA_LIMITE_S=30 nohup "$SCRIPT" true > "$BASE/t7.log" 2>&1 &
sleep 2
limpar_trava
kill "$vivo" 2>/dev/null
r=$(esperar_codigo "$BASE/t7.codigo" 20)
[ ! -d "$TRAVA_DIR" ]; conferir "7 espera e depois pega" 0 "$r" $?

# 8. uso errado: sem comando
TRAVA_CODIGO="$BASE/t8.codigo" nohup "$SCRIPT" > "$BASE/t8.log" 2>&1 &
r=$(esperar_codigo "$BASE/t8.codigo" 20)
[ ! -d "$TRAVA_DIR" ]; conferir "8 sem comando" 92 "$r" $?

echo "falhas: $falhas"
exit "$falhas"
