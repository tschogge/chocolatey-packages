#!/usr/bin/env bash
#
# update.sh – aktualisiert das AdGuard-Chocolatey-Package:
#   1. Holt die neueste AdGuard-for-Windows-Version + Release Notes von GitHub
#      (AdguardTeam/AdguardForWindows, Release-Channel)
#   2. Lädt die MSI-Installationsdateien und berechnet die SHA256-Checksummen
#   3. Erstellt einen neuen Branch, trägt Version + Release Notes in die .nuspec
#      ein und aktualisiert die Checksummen in tools/chocolateyinstall.ps1
#   4. Committet die Änderungen
#
# Aufruf:    ./update.sh
# Exit-Code: 0 = alles aktuell ODER Update erfolgreich committet, 1 = Fehler

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NUSPEC="$SCRIPT_DIR/adguard.nuspec"
PS1="$SCRIPT_DIR/tools/chocolateyinstall.ps1"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"

GH_REPO="AdguardTeam/AdguardForWindows"
GH_API="https://api.github.com/repos/$GH_REPO/releases/latest"

for f in "$NUSPEC" "$PS1"; do
  [[ -f "$f" ]] || { echo "Fehler: Datei nicht gefunden: $f" >&2; exit 1; }
done

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

# --- 1. Neueste Version + Release Notes von GitHub --------------------------
echo "Hole neueste Release-Informationen von GitHub ($GH_REPO) ..."
RELEASE_JSON="$(curl -fsSL --max-time 30 "$GH_API")" || { echo "Fehler: GitHub-API nicht erreichbar." >&2; exit 1; }

NEW_VERSION="$(printf '%s' "$RELEASE_JSON" | grep -oE '"tag_name": *"[^"]+"' | head -n1 | sed -E 's/^"tag_name": *"v?//; s/"$//')"
[[ -n "$NEW_VERSION" ]] || { echo "Fehler: Version konnte nicht aus der API-Antwort gelesen werden." >&2; exit 1; }
echo "Neue AdGuard-Version: $NEW_VERSION"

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

# --- 2. Alte Werte aus dem committeten Stand (HEAD) lesen --------------------
PREFIX="$(git -C "$SCRIPT_DIR" rev-parse --show-prefix)"
NUSPEC_REL="${PREFIX}adguard.nuspec"
PS1_REL="${PREFIX}tools/chocolateyinstall.ps1"

get_var() {
  tr -d '\r' | sed -n "s/^[$]${1}[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" | head -n 1
}
PS1_HEAD="$(git -C "$REPO_ROOT" show "HEAD:$PS1_REL")"
url32="$(printf '%s' "$PS1_HEAD" | get_var url32)"
url64="$(printf '%s' "$PS1_HEAD" | get_var url64)"
old_sum32="$(printf '%s' "$PS1_HEAD" | get_var checksum32)"
old_sum64="$(printf '%s' "$PS1_HEAD" | get_var checksum64)"

# --- 3. Aktuelle Paket-Version aus der nuspec (HEAD) --------------------------
CURRENT_VERSION="$(git -C "$REPO_ROOT" show "HEAD:$NUSPEC_REL" | sed -n 's/.*<version>\([^<]*\)<\/version>.*/\1/p' | head -n1 | tr -d '\r')"
echo "Paket-Version im nuspec (HEAD): $CURRENT_VERSION"

# --- 4. MSIs laden und SHA256 berechnen --------------------------------------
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

# --- 5. Prüfen, ob überhaupt ein Update nötig ist ----------------------------
if [[ "$NEW_VERSION" == "$CURRENT_VERSION" && "${SUM32^^}" == "${old_sum32^^}" && "${SUM64^^}" == "${old_sum64^^}" ]]; then
  echo
  echo "Alles aktuell: Version $CURRENT_VERSION, Checksummen stimmen."
  exit 0
fi

# --- 6. Neuen Branch erstellen ------------------------------------------------
BRANCH="update-adguard-$NEW_VERSION"
if git -C "$REPO_ROOT" checkout -b "$BRANCH" 2>/dev/null; then
  echo "Neuen Branch erstellt: $BRANCH"
else
  git -C "$REPO_ROOT" checkout "$BRANCH"
  echo "Branch $BRANCH existiert bereits, wechsle darauf."
fi

# --- 7. nuspec: Version + Release Notes eintragen ----------------------------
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

# --- 8. ps1: Checksummen aktualisieren ---------------------------------------
sed -i -E "s|^([$]checksum32[[:space:]]*=[[:space:]]*')[0-9a-fA-F]{64}'|\1${SUM32^^}'|" "$PS1"
sed -i -E "s|^([$]checksum64[[:space:]]*=[[:space:]]*')[0-9a-fA-F]{64}'|\1${SUM64^^}'|" "$PS1"

# --- 9. Änderungen verifizieren ----------------------------------------------
grep -q "<version>$NEW_VERSION</version>" "$NUSPEC" || { echo "Fehler: Version wurde nicht in die nuspec geschrieben." >&2; exit 1; }
grep -qi "$SUM32" "$PS1" || { echo "Fehler: 32-bit-Checksumme wurde nicht in die ps1 geschrieben." >&2; exit 1; }
grep -qi "$SUM64" "$PS1" || { echo "Fehler: 64-bit-Checksumme wurde nicht in die ps1 geschrieben." >&2; exit 1; }

# --- 10. Commit ----------------------------------------------------------------
git -C "$REPO_ROOT" add "$NUSPEC" "$PS1"
git -C "$REPO_ROOT" commit -m "Update adguard to $NEW_VERSION

- Version in adguard.nuspec auf $NEW_VERSION aktualisiert
- Release Notes aus dem GitHub-Release v$NEW_VERSION uebernommen
- SHA256-Checksummen in tools/chocolateyinstall.ps1 aktualisiert

Generated by Mistral Vibe.
Co-Authored-By: Mistral Vibe <vibe@mistral.ai>" || { echo "Fehler: Commit fehlgeschlagen (git user.name/user.email konfiguriert?)." >&2; exit 1; }

echo
echo "Fertig! Branch '$BRANCH' mit Update auf AdGuard $NEW_VERSION committet."
echo "Zum Abschliessen noch pushen:  git push -u origin $BRANCH"
