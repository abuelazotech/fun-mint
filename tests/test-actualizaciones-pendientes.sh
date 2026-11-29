#!/usr/bin/env bash
# Pruebas aisladas de verificar_actualizaciones_pendientes() sin tocar el sistema.
set -Eeuo pipefail

RAIZ=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ORIGEN="$RAIZ/src/fun.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export VERDE="" AZUL_CLARO="" AMARILLO="" ROJO="" NC="" NEGRITA=""

sed -n '/^verificar_actualizaciones_pendientes() {/,/^}/p' "$ORIGEN" > "$TMP/funcion.sh"
# shellcheck source=/dev/null
source "$TMP/funcion.sh"

mkdir -p "$TMP/bin" "$TMP/estado"
cat > "$TMP/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
cat "$ESTADO_DIR/apt_s" 2>/dev/null || true
EOF
cat > "$TMP/bin/apt-mark" <<'EOF'
#!/usr/bin/env bash
cat "$ESTADO_DIR/apt_hold" 2>/dev/null || true
EOF
cat > "$TMP/bin/apt-cache" <<'EOF'
#!/usr/bin/env bash
cat "$ESTADO_DIR/apt_policy" 2>/dev/null || true
EOF
cat > "$TMP/bin/notify-send" <<'EOF'
#!/usr/bin/env bash
printf 'notify:%s\n' "$*" >> "$REGISTRO"
EOF
cat > "$TMP/bin/zenity" <<'EOF'
#!/usr/bin/env bash
printf 'zenity:%s\n' "$*" >> "$REGISTRO"
exit "$(cat "$ESTADO_DIR/zenity_rc" 2>/dev/null || printf '0')"
EOF
cat > "$TMP/bin/mintupdate" <<'EOF'
#!/usr/bin/env bash
printf 'mintupdate\n' >> "$REGISTRO"
EOF
chmod +x "$TMP"/bin/*
export PATH="$TMP/bin:$PATH"
export REGISTRO="$TMP/registro"
export ESTADO_DIR="$TMP/estado"

fallos=0
comprobar() {
    local nombre="$1" obtenido="$2" esperado="$3"
    if [ "$obtenido" = "$esperado" ]; then
        printf 'ok   - %s\n' "$nombre"
    else
        printf 'FAIL - %s: esperado [%s], obtenido [%s]\n' "$nombre" "$esperado" "$obtenido"
        fallos=$((fallos + 1))
    fi
}
conteo() { grep -c "$1" "$REGISTRO" 2>/dev/null || true; }
preparar() {
    : > "$REGISTRO"
    printf '%s\n' "$1" > "$ESTADO_DIR/apt_s"
    printf '%s\n' "$2" > "$ESTADO_DIR/apt_hold"
    printf '%s\n' "$3" > "$ESTADO_DIR/apt_policy"
    printf '%s\n' "$4" > "$ESTADO_DIR/zenity_rc"
}

preparar $'Listando... Hecho' '' '' 0
verificar_actualizaciones_pendientes > "$TMP/salida1"
comprobar 'sin pendientes: contador a cero' "$ACTUALIZACIONES_PENDIENTES" '0'
comprobar 'sin pendientes: avisa en terminal' "$(grep -c 'No quedan actualizaciones' "$TMP/salida1" || true)" '1'
comprobar 'sin pendientes: sin notificación de escritorio' "$(conteo '^notify:')" '0'
comprobar 'sin pendientes: sin diálogo' "$(conteo '^zenity:')" '0'

preparar $'Listando... Hecho\nInst foo 1.2 amd64 [upgradable from: 1.1]' '' '' 0
verificar_actualizaciones_pendientes > "$TMP/salida2"
comprobar 'pendiente real: contador a uno' "$ACTUALIZACIONES_PENDIENTES" '1'
comprobar 'pendiente real: nombre en el detalle' "$(grep -c 'foo' "$TMP/salida2" || true)" '1'
comprobar 'pendiente real: notificación de escritorio' "$(conteo '^notify:')" '1'
comprobar 'pendiente real: diálogo' "$(conteo '^zenity:')" '1'
comprobar 'pendiente real: abre mintupdate' "$(conteo '^mintupdate$')" '1'
comprobar 'pendiente real: menciona el gestor' "$(grep -c 'Gestor de Actualizaciones' "$TMP/salida2" || true)" '1'

preparar $'Listando... Hecho' $'linux-image-6.8.0\n' $'linux-image-6.8.0:\n  Installed: 6.8.0-1\n  Candidate: 6.8.0-2\n  Version table:\n' 0
verificar_actualizaciones_pendientes > "$TMP/salida3"
comprobar 'retenido: contador a uno' "$ACTUALIZACIONES_PENDIENTES" '1'
comprobar 'retenido: etiqueta (retenido)' "$(grep -c '(retenido)' "$TMP/salida3" || true)" '1'
comprobar 'retenido: avisa' "$(conteo '^notify:')" '1'

preparar $'Listando... Hecho\nInst foo 1.2 amd64 [upgradable from: 1.1]' '' '' 1
verificar_actualizaciones_pendientes > "$TMP/salida4"
comprobar 'cancelar diálogo: no abre mintupdate' "$(conteo '^mintupdate$')" '0'

if (( fallos )); then
    printf '\n%s pruebas fallidas.\n' "$fallos" >&2
    exit 1
fi
printf '\nTodas las pruebas pasaron.\n'
