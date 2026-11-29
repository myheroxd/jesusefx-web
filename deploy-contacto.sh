#!/usr/bin/env bash
# Publica el Worker "contacto" (formulario y mensajes) sin tocar el sitio estático.
# Va por la sesión de Wrangler (OAuth), igual que deploy-web.sh: no usa tokens de API.
# Uso: ./deploy-contacto.sh [--comprobar]
set -euo pipefail

export PATH="$HOME/.local/share/dsh-tauri/runtime/bin:$PATH"

WS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SESION="$HOME/.config/.wrangler/config/default.toml"

comprobar() {
  echo "== Comprobando el Worker en producción"
  local codigo
  codigo="$(curl -s -o /dev/null -w '%{http_code}' -m 15 https://api.jesusefx.es/mensajes)"
  if [[ "$codigo" == "302" || "$codigo" == "403" ]]; then
    echo "   /mensajes responde $codigo (Cloudflare Access activo)"
  else
    echo "AVISO: /mensajes responde $codigo; revisa la ruta y Access."
  fi
  echo "Listo."
}

if [[ "${1:-}" == "--comprobar" ]]; then
  comprobar
  exit 0
fi

echo "== 1/3 Comprobando la sesión de Wrangler"
if [[ ! -f "$SESION" ]]; then
  echo "ERROR: no hay sesión de Wrangler en $SESION"
  echo "       Ejecuta antes: npx -y wrangler@4.164.0 login"
  exit 1
fi
echo "   Sesión encontrada"

echo "== 2/3 Desplegando el Worker"
cd "$WS"
npx -y wrangler@4.164.0 deploy

echo "== 3/3 Comprobando"
comprobar

if ! git -C "$WS" diff --quiet -- worker.js wrangler.jsonc 2>/dev/null; then
  echo "   Aviso: worker.js o wrangler.jsonc tienen cambios sin commitear."
  echo "          Publica el sitio con ./deploy-web.sh para dejarlo en GitHub."
fi
