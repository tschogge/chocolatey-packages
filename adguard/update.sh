#!/usr/bin/env bash
#
# update.sh – aktualisiert das AdGuard-Chocolatey-Package, aber NUR wenn die
# neueste AdGuard-for-Windows-Version auf GitHub (AdguardTeam/AdguardForWindows,
# Release-Channel) nicht mit der Version im nuspec übereinstimmt:
#   1. Holt die neueste Version von GitHub und vergleicht sie mit der nuspec
#   2. Bei Mismatch: Release Notes holen, MSIs laden, SHA256-Checksummen berechnen
#   3. Neuen Branch erstellen, Version + Release Notes in die .nuspec eintragen,
#      Checksummen in tools/chocolateyinstall.ps1 aktualisieren
#   4. Committet die Änderungen, pusht den Branch und erstellt einen PR
#      (PR nur, wenn GITHUB_TOKEN gesetzt oder die gh CLI verfügbar ist)
#
# Aufruf:    ./update.sh
# Exit-Code: 0 = alles aktuell ODER Update erfolgreich committet, 1 = Fehler

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NUSPEC="$SCRIPT_DIR/adguard.nuspec"
PS1="$SCRIPT_DIR/tools/chocolateyinstall.ps1"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"

GH_REPO="AdguardTeam/AdguardForWindows"
GH_API="${GH_API:-https://api.github.com/repos/$GH_REPO/releases/latest}"

for f in "$NUSPEC" "$PS1"; do
  [[ -f "$f" ]] || { echo "Fehler: Datei nicht gefunden: $f" >&2; exit 1; }
done

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

# --- 1. Neueste Version von GitHub -------------------------------------------
echo "Hole neueste Release-Informationen von GitHub ($GH_REPO) ..."
RELEASE_JSON="$(curl -fsSL --max-time 30 "$GH_API")" || { echo "Fehler: GitHub-API nicht erreichbar." >&2; exit 1; }

NEW_VERSION="$(printf '%s' "$RELEASE_JSON" | grep -oE '"tag_name": *"[^"]+"' | head -n1 | sed -E 's/^"tag_name": *"v?//; s/"$//')"
[[ -n "$NEW_VERSION" ]] || { echo "Fehler: Version konnte nicht aus der API-Antwort gelesen werden." >&2; exit 1; }
echo "Neue AdGuard-Version: $NEW_VERSION"

# --- 2. Paket-Version im nuspec (committeter Stand) ---------------------------
PREFIX="$(git -C "$SCRIPT_DIR" rev-parse --show-prefix)"
NUSPEC_REL="${PREFIX}adguard.nuspec"
PS1_REL="${PREFIX}tools/chocolateyinstall.ps1"
CURRENT_VERSION="$(git -C "$REPO_ROOT" show "HEAD:$NUSPEC_REL" | sed -n 's/.*<version>\([^<]*\)<\/version>.*/\1/p' | head -n1 | tr -d '\r')"
echo "Paket-Version im nuspec (HEAD): $CURRENT_VERSION"

# --- 3. Nur bei Versions-Mismatch wird etwas gemacht ---------------------------
if [[ "$NEW_VERSION" == "$CURRENT_VERSION" ]]; then
  echo
  echo "Alles aktuell: nuspec ist bereits $CURRENT_VERSION – nichts zu tun."
  exit 0
fi
echo "Versions-Mismatch: $CURRENT_VERSION -> $NEW_VERSION, starte Update ..."

# --- 4. Release Notes von GitHub holen ----------------------------------------
if command -v python3 >/dev/null 2>&1; then
  printf '%s' "$RELEASE_JSON" | python3 -c "
import sys, json
body = json.load(sys.stdin).get('body') or ''
sys.stdout.write(body.replace('\r\n', '\n').replace('\r', ''))
" > "$WORKDIR/notes.md"
else
  echo "AdGuard for Windows $NEW_VERSION – Details: https://github.com/$GH_REPO/releases/tag/v$NEW_VERSION" > "$WORKDIR/notes.md"
fi
# XML-Escaping für die nuspec
sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' "$WORKDIR/notes.md" > "$WORKDIR/notes.xml"

# --- 5. Download-URLs aus der ps1-Datei (HEAD) --------------------------------
get_var() {
  tr -d '\r' | sed -n "s/^[$]${1}[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" | head -n 1
}
PS1_HEAD="$(git -C "$REPO_ROOT" show "HEAD:$PS1_REL")"
url32="$(printf '%s' "$PS1_HEAD" | get_var url32)"
url64="$(printf '%s' "$PS1_HEAD" | get_var url64)"

# --- 6. MSIs laden und SHA256 berechnen ----------------------------------------
hash_of() {
  local url="$1" file="$2"
  echo "lade $url ..." >&2
  curl -fsSL -o "$file" "$url" || return 1
  sha256sum "$file" | awk '{print $1}'
}
SUM32="$(hash_of "$url32" "$WORKDIR/setup86.msi")" || { echo "Fehler: Download 32-bit fehlgeschlagen." >&2; exit 1; }
SUM64="$(hash_of "$url64" "$WORKDIR/setup64.msi")" || { echo "Fehler: Download 64-bit fehlgeschlagen." >&2; exit 1; }
echo "SHA256 32-bit: $SUM32"
echo "SHA256 64-bit: $SUM64"

# --- 7. Neuen Branch erstellen ------------------------------------------------
BRANCH="update-adguard-$NEW_VERSION"
if git -C "$REPO_ROOT" checkout -b "$BRANCH" 2>/dev/null; then
  echo "Neuen Branch erstellt: $BRANCH"
else
  git -C "$REPO_ROOT" checkout "$BRANCH"
  echo "Branch $BRANCH existiert bereits, wechsle darauf."
fi

# --- 8. nuspec: Version + Release Notes eintragen ----------------------------
sed -i -E "s|(<version>)[^<]*(</version>)|\1$NEW_VERSION\2|" "$NUSPEC"
awk -v notes="$WORKDIR/notes.xml" '
  /__REPLACE_OR_REMOVE__/ {
    printf "    <releaseNotes>\r\n"
    while ((getline line < notes) > 0) printf "      %s\r\n", line
    close(notes)
    printf "    </releaseNotes>\r\n"
    next
  }
  { print }
' "$NUSPEC" > "$NUSPEC.tmp" && mv "$NUSPEC.tmp" "$NUSPEC"

# --- 9. ps1: Checksummen aktualisieren ---------------------------------------
sed -i -E "s|^([$]checksum32[[:space:]]*=[[:space:]]*')[0-9a-fA-F]{64}'|\1${SUM32^^}'|" "$PS1"
sed -i -E "s|^([$]checksum64[[:space:]]*=[[:space:]]*')[0-9a-fA-F]{64}'|\1${SUM64^^}'|" "$PS1"

# --- 10. Änderungen verifizieren ---------------------------------------------
grep -q "<version>$NEW_VERSION</version>" "$NUSPEC" || { echo "Fehler: Version wurde nicht in die nuspec geschrieben." >&2; exit 1; }
grep -qi "$SUM32" "$PS1" || { echo "Fehler: 32-bit-Checksumme wurde nicht in die ps1 geschrieben." >&2; exit 1; }
grep -qi "$SUM64" "$PS1" || { echo "Fehler: 64-bit-Checksumme wurde nicht in die ps1 geschrieben." >&2; exit 1; }

# --- 11. Commit ----------------------------------------------------------------
git -C "$REPO_ROOT" add "$NUSPEC" "$PS1"
git -C "$REPO_ROOT" commit -m "Update adguard to $NEW_VERSION

- Version in adguard.nuspec auf $NEW_VERSION aktualisiert
- Release Notes aus dem GitHub-Release v$NEW_VERSION uebernommen
- SHA256-Checksummen in tools/chocolateyinstall.ps1 aktualisiert

Generated by Mistral Vibe.
Co-Authored-By: Mistral Vibe <vibe@mistral.ai>" || { echo "Fehler: Commit fehlgeschlagen (git user.name/user.email konfiguriert?)." >&2; exit 1; }

# --- 12. Branch pushen ----------------------------------------------------------
echo "Pushe Branch '$BRANCH' ..."
git -C "$REPO_ROOT" push -u origin "$BRANCH" || { echo "Fehler: Push fehlgeschlagen (Credentials?)." >&2; exit 1; }

# --- 13. Pull Request erstellen (best effort) -----------------------------------
REMOTE_URL="$(git -C "$REPO_ROOT" remote get-url origin)"
REPO_SLUG="$(printf '%s' "$REMOTE_URL" | sed -E 's|.*github\.com[:/]|; s|\.git$||')"
REPO_OWNER="${REPO_SLUG%%/*}"
BASE_BRANCH="$(git -C "$REPO_ROOT" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')"
BASE_BRANCH="${BASE_BRANCH:-main}"
PR_BODY="Automatisches Update: adguard $CURRENT_VERSION -> $NEW_VERSION (nuspec-Version, Release Notes und SHA256-Checksummen via adguard/update.sh aktualisiert)"

if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  API_BASE="https://api.github.com/repos/$REPO_SLUG"
  EXISTING_PR="$(curl -fsSL -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" "$API_BASE/pulls?head=$REPO_OWNER:$BRANCH&state=open" | grep -oE '"number": *[0-9]+' | head -n1 | grep -oE '[0-9]+')"
  if [[ -n "$EXISTING_PR" ]]; then
    PR_URL="$(curl -fsSL -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" "$API_BASE/pulls/$EXISTING_PR" | grep -oE '"html_url": *"[^"]+"' | head -n1 | cut -d'"' -f4)"
    echo "PR #$EXISTING_PR existiert bereits: $PR_URL"
  else
    PR_URL="$(curl -fsSL -X POST -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" -d "{\"title\":\"Update adguard to $NEW_VERSION\",\"head\":\"$BRANCH\",\"base\":\"$BASE_BRANCH\",\"body\":\"$PR_BODY\"}" "$API_BASE/pulls" | grep -oE '"html_url": *"[^"]+"' | head -n1 | cut -d'"' -f4)"
    echo "PR erstellt: $PR_URL"
  fi
elif command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  PR_URL="$(gh pr create --repo "$REPO_SLUG" --base "$BASE_BRANCH" --head "$BRANCH" --title "Update adguard to $NEW_VERSION" --body "$PR_BODY" 2>/dev/null)"
  [[ -n "$PR_URL" ]] && echo "PR erstellt: $PR_URL"
else
  echo "Kein GITHUB_TOKEN und kein gh gefunden – PR manuell erstellen:"
  echo "  https://github.com/$REPO_SLUG/pull/new/$BRANCH"
fi

echo
echo "Fertig! Update auf AdGuard $NEW_VERSION committet und Branch '$BRANCH' gepusht."
