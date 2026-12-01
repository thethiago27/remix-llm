#!/bin/sh
# Teste do trava-build.sh com travas temporárias e comandos simples (sem swift).
# Roda em /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/trava-teste/ e nunca toca na trava de verdade.
# TRAVA_SCRIPT escolhe o script testado (padrão: a fonte, nesta pasta); use-o para conferir a cópia em /Users/thiagosouza/.remix-llm-trava/.
set -u

AQUI=$(cd "$(dirname "$0")" && pwd)
SCRIPT=${TRAVA_SCRIPT:-"$AQUI/trava-build.sh"}
BASE=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/trava-teste
mkdir -p "$BASE"
# códigos e logs de uma rodada anterior fariam o teste ler o resultado velho
rm -f "$BASE"/t*.codigo "$BASE"/t*.log "$BASE"/neto.pid "$BASE"/arquivo-no-lugar
TRAVA_DIR="$BASE/trava"
TRAVA_CHAT="teste-da-trava"
export TRAVA_DIR TRAVA_CHAT
falhas=0
echo "script testado: $SCRIPT"

limpar_trava() { rm -f "$1/dono"; rmdir "$1" 2>/dev/null; return 0; }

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

morto() { kill -0 "$1" 2>&1 | grep -qi "no such process"; }

# O filho morreu? O script grava "rodando (pid N, ...)" no log. O `ps` e o `pgrep` são bloqueados no sandbox dos agentes.
filho_morto() {
    f=$(sed -n 's/.*rodando (pid \([0-9][0-9]*\).*/\1/p' "$1" | head -n 1)
    [ -n "$f" ] && morto "$f"
}

# 1. sleep 2: roda, devolve 0 e solta a trava
limpar_trava "$TRAVA_DIR"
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
limpar_trava "$TRAVA_DIR"
mkdir "$TRAVA_DIR"
pmorto=99999
until morto "$pmorto"; do pmorto=$((pmorto - 1)); done
printf 'chat: outra\npid: %s\nhora: 2026-12-01\ncomando: swift test\n' "$pmorto" > "$TRAVA_DIR/dono"
antes=$(cat "$TRAVA_DIR/dono")
TRAVA_CODIGO="$BASE/t4.codigo" TRAVA_GRACA_S=1 nohup "$SCRIPT" sleep 1 > "$BASE/t4.log" 2>&1 &
r=$(esperar_codigo "$BASE/t4.codigo" 20)
[ -d "$TRAVA_DIR" ] && [ "$(cat "$TRAVA_DIR/dono")" = "$antes" ]; conferir "4 PID morto ($pmorto)" 91 "$r" $?
limpar_trava "$TRAVA_DIR"

# 5. trava ocupada sem dono (sem PID): espera a graça, sai com 91 e não apaga nada
mkdir "$TRAVA_DIR"
TRAVA_CODIGO="$BASE/t5.codigo" TRAVA_GRACA_S=1 nohup "$SCRIPT" sleep 1 > "$BASE/t5.log" 2>&1 &
r=$(esperar_codigo "$BASE/t5.codigo" 20)
[ -d "$TRAVA_DIR" ] && [ ! -f "$TRAVA_DIR/dono" ]; conferir "5 sem PID" 91 "$r" $?
limpar_trava "$TRAVA_DIR"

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
limpar_trava "$TRAVA_DIR"

# 7. trava ocupada que se solta: espera, pega, roda e devolve 0
sleep 43 &
vivo=$!
mkdir "$TRAVA_DIR"
printf 'chat: outra\npid: %s\nhora: 2026-12-01\ncomando: swift build\n' "$vivo" > "$TRAVA_DIR/dono"
TRAVA_CODIGO="$BASE/t7.codigo" TRAVA_PASSO_S=1 TRAVA_LIMITE_S=30 nohup "$SCRIPT" true > "$BASE/t7.log" 2>&1 &
sleep 2
limpar_trava "$TRAVA_DIR"
kill "$vivo" 2>/dev/null
r=$(esperar_codigo "$BASE/t7.codigo" 20)
[ ! -d "$TRAVA_DIR" ]; conferir "7 espera e depois pega" 0 "$r" $?

# 8. uso errado: sem comando
TRAVA_CODIGO="$BASE/t8.codigo" nohup "$SCRIPT" > "$BASE/t8.log" 2>&1 &
r=$(esperar_codigo "$BASE/t8.codigo" 20)
[ ! -d "$TRAVA_DIR" ]; conferir "8 sem comando" 92 "$r" $?

# 9. TERM no script com um neto rodando (o caso C da R2): o grupo inteiro para antes de a trava se soltar
TRAVA_CODIGO="$BASE/t9.codigo" nohup "$SCRIPT" sh -c 'sleep 25 & echo $! > "$1/neto.pid"; wait' _ "$BASE" > "$BASE/t9.log" 2>&1 &
p=$!
sleep 2
kill -TERM "$p"
r=$(esperar_codigo "$BASE/t9.codigo" 30)
neto=$(cat "$BASE/neto.pid" 2>/dev/null)
[ ! -d "$TRAVA_DIR" ] && [ -n "$neto" ] && morto "$neto"; conferir "9 TERM com neto (sleep 25, pid $neto): o neto parou" 143 "$r" $?
[ -n "$neto" ] && kill -TERM "$neto" 2>/dev/null

# 10. a trava é um arquivo: o mkdir falha sem ser "ocupada"; sai com 94 e o erro no log
: > "$BASE/arquivo-no-lugar"
TRAVA_DIR="$BASE/arquivo-no-lugar" TRAVA_CODIGO="$BASE/t10.codigo" TRAVA_GRACA_S=1 nohup "$SCRIPT" true > "$BASE/t10.log" 2>&1 &
r=$(esperar_codigo "$BASE/t10.codigo" 15)
grep -qi "file exists" "$BASE/t10.log"; conferir "10 trava é um arquivo (erro do mkdir no log)" 94 "$r" $?
rm -f "$BASE/arquivo-no-lugar"

# 11. a pasta-mãe da trava não existe: sai com 94
TRAVA_DIR="$BASE/nao-existe/trava" TRAVA_CODIGO="$BASE/t11.codigo" TRAVA_GRACA_S=1 nohup "$SCRIPT" true > "$BASE/t11.log" 2>&1 &
r=$(esperar_codigo "$BASE/t11.codigo" 15)
grep -qi "no such file" "$BASE/t11.log"; conferir "11 pasta-mãe que falta (erro do mkdir no log)" 94 "$r" $?

# 12. a trava de X é apagada à mão e Y a pega: X, ao terminar, não solta a de Y (o caso B da R2)
limpar_trava "$TRAVA_DIR"
TRAVA_CODIGO="$BASE/t12x.codigo" nohup "$SCRIPT" sleep 4 > "$BASE/t12x.log" 2>&1 &
sleep 1
limpar_trava "$TRAVA_DIR"
TRAVA_CODIGO="$BASE/t12y.codigo" nohup "$SCRIPT" sleep 7 > "$BASE/t12y.log" 2>&1 &
py=$!
rx=$(esperar_codigo "$BASE/t12x.codigo" 15)
sleep 1
[ -d "$TRAVA_DIR" ] && [ "$(sed -n 's/^pid: //p' "$TRAVA_DIR/dono")" = "$py" ] && grep -q "não é mais minha" "$BASE/t12x.log"
conferir "12 X não solta a trava de Y" 0 "$rx" $?
ry=$(esperar_codigo "$BASE/t12y.codigo" 15)
[ ! -d "$TRAVA_DIR" ] && grep -q "trava solta" "$BASE/t12y.log"; conferir "12 Y solta a própria trava no fim" 0 "$ry" $?

# 13. TRAVA_CODIGO numa pasta que não existe: sai com 92, sem rodar o comando nem pegar a trava
TRAVA_CODIGO="$BASE/nao-existe/t13.codigo" nohup "$SCRIPT" sh -c ': > "$1/t13-rodou"' _ "$BASE" > "$BASE/t13.log" 2>&1 &
p=$!
sleep 2
morto "$p" && [ ! -d "$TRAVA_DIR" ] && [ ! -f "$BASE/t13-rodou" ] && grep -q "pasta de TRAVA_CODIGO não existe" "$BASE/t13.log"
conferir "13 pasta do código que falta (sai antes, sem rodar)" 92 92 $?
rm -f "$BASE/t13-rodou"

# 14. TERM no script com um comando que ignora o TERM (o caso N1 da R3): INT, TERM e KILL ao grupo; 143 em menos de 18 s
limpar_trava "$TRAVA_DIR"
TRAVA_CODIGO="$BASE/t14.codigo" nohup "$SCRIPT" sh -c 'trap "" TERM; sleep 30' > "$BASE/t14.log" 2>&1 &
p=$!
sleep 2
t0=$(date +%s)
kill -TERM "$p"
n=0
while [ ! -f "$BASE/t14.codigo" ] && [ "$n" -lt 150 ]; do sleep 0.2; n=$((n + 1)); done  # olhar a cada 0,2 s, para medir bem
r=$(cat "$BASE/t14.codigo" 2>/dev/null || echo sem-codigo)
t1=$(date +%s)
dt=$((t1 - t0))
[ ! -d "$TRAVA_DIR" ] && [ "$dt" -lt 18 ] && grep -q "mando KILL" "$BASE/t14.log"; conferir "14 comando que ignora o TERM ($dt s do TERM ao código)" 143 "$r" $?

echo "falhas: $falhas"
exit "$falhas"
