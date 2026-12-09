#!/usr/bin/env bash
# Comprobación local antes de publicar: los enlaces internos del HTML apuntan a
# ficheros que existen y el sitemap coincide con las páginas publicables.
# Uso: ./verificar-local.sh [directorio del repositorio]
set -uo pipefail

SRC="$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")}" && pwd -P)"
DOMINIO="https://jesusefx.es"
fallos=0

fallo() { printf 'FALLO %s\n' "$1"; fallos=$((fallos + 1)); }

# Ruta pedida por un enlace -> fichero que la sirve:
# / -> index.html, /cv -> cv.html, /notas/ -> notas/index.html.
resolver() {
  local enlace="$1" origen="$2" ruta candidato
  enlace="${enlace%%#*}"
  enlace="${enlace%%\?*}"
  [[ -n "$enlace" ]] || return 1
  if [[ "$enlace" == /* ]]; then
    ruta="$SRC$enlace"
  else
    ruta="$(dirname -- "$SRC/$origen")/$enlace"
  fi
  ruta="$(realpath -m -- "$ruta")"
  [[ "$ruta" == "$SRC" || "$ruta" == "$SRC"/* ]] || return 1
  for candidato in "$ruta" "$ruta.html" "$ruta/index.html"; do
    if [[ -f "$candidato" ]]; then
      printf '%s\n' "$candidato"
      return 0
    fi
  done
  return 1
}

paginas=()
while IFS= read -r f; do
  paginas+=("$f")
done < <(cd "$SRC" && { ls *.html 2>/dev/null; ls notas/*.html 2>/dev/null; } | sort)

echo "== Enlaces internos"
enlaces=0
declare -A visto=()
for pagina in "${paginas[@]}"; do
  while IFS= read -r enlace; do
    case "$enlace" in
      ''|http://*|https://*|mailto:*|tel:*|javascript:*|data:*|\#*) continue ;;
    esac
    clave="$pagina|$enlace"
    [[ -n "${visto[$clave]:-}" ]] && continue
    visto[$clave]=1
    enlaces=$((enlaces + 1))
    resolver "$enlace" "$pagina" >/dev/null ||
      fallo "$pagina: $enlace no apunta a ningún fichero"
  done < <(grep -ohE '(href|src)="[^"]*"' "$SRC/$pagina" 2>/dev/null |
             sed -E 's/^[a-zA-Z]+="//; s/"$//')
done
printf 'Páginas: %d · enlaces internos: %d\n' "${#paginas[@]}" "$enlaces"

echo
echo "== Sitemap"
declare -A cubiertos=()
if [[ ! -f "$SRC/sitemap.xml" ]]; then
  fallo "no existe sitemap.xml"
else
  urls=0
  while IFS= read -r url; do
    [[ -n "$url" ]] || continue
    urls=$((urls + 1))
    if [[ "$url" != "$DOMINIO" && "$url" != "$DOMINIO"/* ]]; then
      fallo "sitemap: $url no es del dominio $DOMINIO"
      continue
    fi
    ruta="${url#"$DOMINIO"}"
    [[ -n "$ruta" ]] || ruta="/"
    if fichero="$(resolver "$ruta" index.html)"; then
      cubiertos["$fichero"]=1
    else
      fallo "sitemap: $url no tiene fichero que la sirva"
    fi
  done < <(grep -oE '<loc>[^<]+</loc>' "$SRC/sitemap.xml" |
             sed -e 's|<loc>||' -e 's|</loc>||' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
  printf 'URLs en el sitemap: %d\n' "$urls"
  for pagina in "${paginas[@]}"; do
    [[ "$pagina" == "404.html" ]] && continue
    [[ -n "${cubiertos["$SRC/$pagina"]:-}" ]] || fallo "sitemap: falta $pagina"
  done
fi

echo
if [[ "$fallos" -eq 0 ]]; then
  echo "Todo correcto."
else
  printf '%d problema(s): el sitio no cuadra, no se publica.\n' "$fallos"
  exit 1
fi
