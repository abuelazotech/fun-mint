#!/usr/bin/env bash
# Pruebas aisladas de verificar_actualizaciones_pendientes() sin tocar el sistema.
set -Eeuo pipefail

RAIZ=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ORIGEN="$RAIZ/src/fun.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

export VERDE="" AZUL_CLARO="" AMARILLO="" ROJO="" NC="" NEGRITA=""

sed -n '/^contar_actualizaciones() {/,/^}/p;/^verificar_actualizaciones_pendientes() {/,/^}/p;/^verificar_firmware() {/,/^}/p;/^verificar_snap() {/,/^}/p' "$ORIGEN" > "$TMP/funcion.sh"
# shellcheck source=/dev/null
source "$TMP/funcion.sh"

mkdir -p "$TMP/bin" "$TMP/estado"
cat > "$TMP/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-s" ] && [ "${2:-}" = "install" ]; then
  # Simulación por paquete para resolver kept-back.
  shift 2
  [ "${1:-}" = "--" ] && shift
  pkg="${1:-}"
  casefile="$ESTADO_DIR/apt_install_${pkg}"
  if [ -f "$casefile" ]; then
    cat "$casefile"
    exit "$(cat "${casefile}.rc" 2>/dev/null || echo 0)"
  fi
  # Por defecto: instalable (simulación limpia que instala el paquete).
  echo "Inst $pkg 0.0 amd64 []"
  exit 0
fi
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
cat > "$TMP/bin/fwupdmgr" <<'EOF'
#!/usr/bin/env bash
printf 'fwupdmgr:%s\n' "$*" >> "$REGISTRO"
cat "$ESTADO_DIR/fwupd" 2>/dev/null || true
EOF
cat > "$TMP/bin/snap" <<'EOF'
#!/usr/bin/env bash
printf 'snap:%s\n' "$*" >> "$REGISTRO"
cat "$ESTADO_DIR/snap" 2>/dev/null || true
EOF
cat > "$TMP/bin/sudo" <<'EOF'
#!/usr/bin/env bash
"$@"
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

preparar $'Listando... Hecho\nInst foo 1.2 amd64 [actualizable desde: 1.1]\nInst bar 2.0 amd64 [actualizable desde: 1.9]' '' '' 0
comprobar 'conteo independiente del idioma' "$(contar_actualizaciones)" '2'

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

preparar $'Listando... Hecho\nThe following packages have been kept back:\n  libc6 libssl3\nListando... Hecho' '' '' 0
verificar_actualizaciones_pendientes > "$TMP/salida_kept"
comprobar 'kept back resoluble: contador a dos' "$ACTUALIZACIONES_PENDIENTES" '2'
comprobar 'kept back resoluble: etiqueta de dependencias' "$(grep -c '(dependencias)' "$TMP/salida_kept" || true)" '2'

# Kept-back con dependencias imposibles (falso positivo): no debe avisar.
preparar $'Listando... Hecho\nThe following packages have been kept back:\n  megasync\nListando... Hecho' '' '' 0
cat > "$ESTADO_DIR/apt_install_megasync" <<'SIM'
The following packages have unmet dependencies:
 megasync : Depends: libicu70 (>= 70.1-1~) but it is not installable
E: Unable to correct problems, you have held broken packages.
SIM
printf '100\n' > "$ESTADO_DIR/apt_install_megasync.rc"
verificar_actualizaciones_pendientes > "$TMP/salida_broken"
comprobar 'kept back no resoluble: no cuenta como pendiente' "$ACTUALIZACIONES_PENDIENTES" '0'
comprobar 'kept back no resoluble: sin notificación' "$(conteo '^notify:')" '0'

preparar $'Listando... Hecho' $'paquete-raro\n' $'paquete-raro:\n  Installed: 1.0\n  Candidate: (none)\n  Version table:\n' 0
verificar_actualizaciones_pendientes > "$TMP/salida_none"
comprobar 'candidata (none): no cuenta como pendiente' "$ACTUALIZACIONES_PENDIENTES" '0'

preparar $'Listando... Hecho' $'linux-image-6.8.0\n' $'linux-image-6.8.0:\n  Installed: 6.8.0-1\n  Candidate: 6.8.0-2\n  Version table:\n' 0
verificar_actualizaciones_pendientes > "$TMP/salida3"
comprobar 'retenido: contador a uno' "$ACTUALIZACIONES_PENDIENTES" '1'
comprobar 'retenido: etiqueta (retenido)' "$(grep -c '(retenido)' "$TMP/salida3" || true)" '1'
comprobar 'retenido: avisa' "$(conteo '^notify:')" '1'

preparar $'Listando... Hecho' $'linux-image-6.8.0\n' $'linux-image-6.8.0:\n  Instalados: 6.8.0-1\n  Candidato: 6.8.0-2\n  Tabla de versión:\n' 0
verificar_actualizaciones_pendientes > "$TMP/salida_es"
comprobar 'retenido con policy en español: contador a uno' "$ACTUALIZACIONES_PENDIENTES" '1'
comprobar 'retenido con policy en español: etiqueta' "$(grep -c '(retenido)' "$TMP/salida_es" || true)" '1'

preparar $'Listando... Hecho\nInst foo 1.2 amd64 [upgradable from: 1.1]' '' '' 1
verificar_actualizaciones_pendientes > "$TMP/salida4"
comprobar 'cancelar diálogo: no abre mintupdate' "$(conteo '^mintupdate$')" '0'

ACTUALIZAR_FIRMWARE=0
ACTUALIZAR_SNAP=0
printf 'Devices with no available firmware updates:\n' > "$ESTADO_DIR/fwupd"
verificar_firmware > "$TMP/salida_fw0"
comprobar 'firmware al día: contador a cero' "$FIRMWARE_PENDIENTE" '0'
comprobar 'firmware al día: estado' "$(printf '%s' "$ESTADO_FIRMWARE" | grep -c 'Al día' || true)" '1'

printf 'UEFI dbx:\n   New version: 20260707\n' > "$ESTADO_DIR/fwupd"
verificar_firmware > "$TMP/salida_fw1"
comprobar 'firmware pendiente: contador a uno' "$FIRMWARE_PENDIENTE" '1'
comprobar 'firmware sin flag: no aplica' "$(conteo '^fwupdmgr:update')" '0'
comprobar 'firmware sin flag: sugiere --firmware' "$(grep -c -- '--firmware' "$TMP/salida_fw1" || true)" '1'
ACTUALIZAR_FIRMWARE=1
verificar_firmware > "$TMP/salida_fw2"
comprobar 'firmware con flag: aplica' "$(conteo '^fwupdmgr:update')" '1'
comprobar 'firmware con flag: contador a cero' "$FIRMWARE_PENDIENTE" '0'
ACTUALIZAR_FIRMWARE=0

printf 'Todos los snaps están actualizados.\n' > "$ESTADO_DIR/snap"
verificar_snap > "$TMP/salida_snap0"
comprobar 'snap al día: contador a cero' "$SNAP_PENDIENTE" '0'

printf 'Name  Version  Rev\nfoo  1.2     10\nbar  2.0     20\n' > "$ESTADO_DIR/snap"
verificar_snap > "$TMP/salida_snap1"
comprobar 'snap pendiente: contador a dos' "$SNAP_PENDIENTE" '2'
comprobar 'snap sin flag: no refresca' "$(conteo '^snap:refresh$')" '0'
ACTUALIZAR_SNAP=1
verificar_snap > "$TMP/salida_snap2"
comprobar 'snap con flag: refresca' "$(conteo '^snap:refresh$')" '1'
comprobar 'snap con flag: contador a cero' "$SNAP_PENDIENTE" '0'

if (( fallos )); then
    printf '\n%s pruebas fallidas.\n' "$fallos" >&2
    exit 1
fi
printf '\nTodas las pruebas pasaron.\n'
