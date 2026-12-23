#!/usr/bin/env bash
# Despliega jesusefx.es (Worker "web") desde este repositorio.
# Uso: ./deploy-web.sh ["mensaje del commit"]
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="/tmp/site-build-web"
ACCOUNT_ID="0e1ecd6fae57c76cdd054e50f2d810b7"
ZONE_ID="f24bb7bbe6b7b81da2f7d337b2281ea0"

FILES=(index.html 404.html cv.html cv.pdf cv-en.pdf privacidad.html aviso-legal.html
       robots.txt sitemap.xml estilo.css _redirects
       favicon.svg favicon.ico favicon-16.png favicon-32.png favicon-192.png
       favicon-512.png favicon-512-maskable.png apple-touch-icon.png
       og-image.png browserconfig.xml site.webmanifest)

echo "== 1/6 Comprobando enlaces, sitemap y secretos"
if ! "$SRC/verificar-local.sh" "$SRC"; then
  echo
  echo "ERROR: el sitio no cuadra (enlaces o sitemap). No se ha desplegado nada."
  exit 1
fi
if ! ( cd "$SRC" && ./githooks/pre-commit --todo ); then
  echo
  echo "ERROR: hay algo que no debe subirse (secreto o dato personal). No se ha desplegado nada."
  exit 1
fi

echo "== 2/6 Comprobando credenciales"
# Credenciales: token (si sirve) o sesión de Wrangler (npx wrangler login).
# El token es opcional a propósito: si le faltan permisos de Workers, se usa OAuth.
TOKEN_FILE="$HOME/.config/cloudflare/deploy-token"
TOKEN=""
if [[ -f "$TOKEN_FILE" ]] && curl -s -H "Authorization: Bearer $(<"$TOKEN_FILE")" \
     https://api.cloudflare.com/client/v4/user/tokens/verify | grep -q '"status":"active"'; then
  TOKEN="$(<"$TOKEN_FILE")"
  echo "   Token válido ($TOKEN_FILE)"
else
  echo "   Sin token utilizable: se desplegará con la sesión de Wrangler"
  echo "   (si falla: npx wrangler login)"
fi

echo "== 3/6 Preparando el paquete de despliegue"
rm -rf "$BUILD"
mkdir -p "$BUILD/public/.well-known"
for f in "${FILES[@]}"; do
  cp "$SRC/$f" "$BUILD/public/$f"
done
cp "$SRC/.well-known/discord" "$BUILD/public/.well-known/discord"
cp -a "$SRC/notas" "$BUILD/public/notas"
cp -a "$SRC/capturas" "$BUILD/public/capturas"
cp "$SRC/4f9c2d7a1b8e6c3f5a2d9e7b1c4f8a63.txt" "$BUILD/public/"

cat > "$BUILD/wrangler.jsonc" <<'JSON'
{
  "name": "web",
  "compatibility_date": "2026-11-14",
  "assets": {
    "directory": "./public",
    "html_handling": "auto-trailing-slash",
    "not_found_handling": "404-page"
  },
  "workers_dev": false,
  "preview_urls": false
}
JSON

echo "== 4/6 Desplegando en Cloudflare"
cd "$BUILD"
desplegar_con_token() {
  CLOUDFLARE_API_TOKEN="$TOKEN" CLOUDFLARE_ACCOUNT_ID="$ACCOUNT_ID" \
    npx -y wrangler@4.164.0 deploy
}
desplegar_con_oauth() {
  CLOUDFLARE_ACCOUNT_ID="$ACCOUNT_ID" npx -y wrangler@4.164.0 deploy
}

  # El token del fichero solo sirve para purgar la caché: no tiene permisos
  # de Workers. El despliegue va por la sesión de Wrangler, y el token queda
  # de reserva para cuando esa sesión no exista.
  SESION_WRANGLER="$HOME/.config/.wrangler/config/default.toml"
  MODO=""
  if [[ -f "$SESION_WRANGLER" ]]; then
    if desplegar_con_oauth; then
      MODO="oauth"
    fi
  fi
  if [[ -z "$MODO" && -n "$TOKEN" ]]; then
    if desplegar_con_token; then
      MODO="token"
    fi
  fi
  if [[ -z "$MODO" ]]; then
    echo "ERROR: no se pudo desplegar ni con OAuth ni con token."
    echo "       Ejecuta: npx -y wrangler@4.164.0 login"
    exit 1
  fi
  echo "   Desplegado con $MODO"

if [[ -n "$TOKEN" ]]; then
  echo "   Purgando la caché del dominio"
  RESPUESTA=$(curl -s -X POST "https://api.cloudflare.com/client/v4/zones/$ZONE_ID/purge_cache" \
    -H "Authorization: Bearer $TOKEN" -H 'content-type: application/json' \
    -d '{"purge_everything":true}')
  if grep -q '"success":true' <<<"$RESPUESTA"; then
    echo "   Caché purgada"
  else
    echo "   AVISO: la purga ha fallado. El HTML nuevo puede tardar en verse."
    echo "   Respuesta de Cloudflare: $(head -c 200 <<<"$RESPUESTA")"
  fi
else
  echo "   AVISO: sin token no se puede purgar la caché."
  echo "   El despliegue está subido, pero el HTML nuevo puede tardar en verse."
fi

echo
echo "== 5/6 Comprobación"
# Las rutas salen del sitemap, para no tener que mantener una lista a mano;
# se añaden los ficheros que no van en él.
rutas=$(sed -n 's|.*<loc>https://jesusefx\.es\(/.*\)</loc>.*|\1|p' "$BUILD/public/sitemap.xml")
for u in /sitemap.xml /cv.pdf /cv-en.pdf /robots.txt $rutas; do
  printf '%-52s ' "$u"
  curl -s -o /dev/null -w '%{http_code}\n' "https://jesusefx.es$u"
done
printf '%-16s ' "404"
curl -s -o /dev/null -w '%{http_code}\n' https://jesusefx.es/no-existe

echo
echo "== 6/6 Sincronizando con GitHub"
cd "$SRC"
if [[ -z "$(git status --porcelain)" ]]; then
  echo "Sin cambios en el repositorio: nada que commitear."
else
  git add -A

  PELIGROSOS="$(git diff --cached --name-only | grep -E '(^|/)(\.env(\..*)?|.*\.pem|.*\.key|id_(rsa|ed25519)|deploy-token)$' || true)"
  if [[ -n "$PELIGROSOS" ]]; then
    echo "ERROR: hay ficheros que parecen secretos en el commit:"
    echo "$PELIGROSOS"
    echo "Quitados del índice; revisa antes de volver a desplegar."
    git reset -q
    exit 1
  fi

  if git diff --cached -U0 | grep -aE '^\+.*(BEGIN [A-Z ]*PRIVATE KEY|Bearer [A-Za-z0-9._-]{20,}|ghp_[A-Za-z0-9]{30,}|sk-[A-Za-z0-9]{20,})' > /dev/null; then
    echo "ERROR: una línea añadida contiene algo que parece un token o una clave privada."
    echo "Commit cancelado; revisa los cambios."
    git reset -q
    exit 1
  fi

  MENSAJE="${1:-Despliegue automático $(date '+%Y-%m-%d %H:%M')}"
  git commit -q -m "$MENSAJE"
  echo "Commit creado: $(git log --oneline -1)"
fi

if [[ -z "$(git log --oneline origin/main..HEAD 2>/dev/null)" ]]; then
  echo "GitHub ya está al día."
else
  # Las credenciales de GitHub las resuelve `gh` (gh auth setup-git), que solo
  # responde para github.com. Si fallara el push, el aviso lo da git.
  if git push -q origin main 2>/dev/null; then
    echo "Subido a GitHub: $(git log --oneline -1)"
  else
    echo "AVISO: el despliegue está hecho, pero no se pudo subir a GitHub."
    echo "Para arreglarlo: gh auth status"
    exit 1
  fi
fi
