#!/bin/zsh
# KRITIK (docs/mac-kritik.md): postaví Mac Debug build a udělá sadu snímků okna přes DebugSnap
# (App/DebugSnap.swift, demo režimy v Editor/EditorView.swift demoSetup a Home/HomeView.swift).
#
# Použití:   scripts/mac-kritik.sh [výstupní složka]
#   Výchozí složka: BOMBOCUT/assets/mac-kritik/<datum-čas>-<commit> (vedle repa, mimo git).
#   KRITIK_SKIP_BUILD=1  použije poslední build (rychlejší, když se kód nezměnil)
#   KRITIK_LANG=en       jazyk appky (výchozí cs)
#   KRITIK_ONLY=13       jen 13" sada (nebo 4k, nebo setup, nebo uvod = domov, volba velikosti a celý úvod, blok 30)
#   KRITIK_DD=složka     vlastní derived data (když staví víc sessions najednou)
#   KRITIK_MATCH=vzor    jen snímky se jménem podle vzoru (např. "nastaveni|export"), do nové složky
#
# Snímky: 1 pixel = 1 bod obrazovky Macu (BOMBO_SNAP_PX = šířka okna), takže míry jdou číst přímo v pixelech.
#   13" MacBook: okno 1470 x 920, Velikost ovládání Normální (výchozí na displeji užším než 2000 bodů)
#   4K monitor:  okno 2560 x 1400, Velikost ovládání Větší (výchozí na širokém displeji)
# Appka běží s CFFIXED_USER_HOME na vlastní testovací složce, do skutečných Dokumentů nic nepíše.
# Nemění kód ani nastavení. Na konci vypíše složku se snímky a seznam (index.md).

set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
COMMON=$(cd "$REPO" && git rev-parse --path-format=absolute --git-common-dir)
BOMBO=$(dirname "$(dirname "$COMMON")")          # .../BOMBOCUT (strih/.git -> BOMBOCUT)
COMMIT=$(cd "$REPO" && git rev-parse --short HEAD)
OUT=${1:-"$BOMBO/assets/mac-kritik/$(date +%Y-%m-%d-%H%M)-$COMMIT"}
# derived data mimo git; KRITIK_DD = vlastní složka (souběžné sessions si jinak přepisují build)
DD=${KRITIK_DD:-"$BOMBO/backups/mac-kritik-build"}
APP="$DD/Build/Products/Debug-maccatalyst/Bombocut.app"
LANG_APP=${KRITIK_LANG:-cs}
ONLY=${KRITIK_ONLY:-}
XCODEGEN=$(command -v xcodegen || echo "$HOME/.local/bin/xcodegen")

mkdir -p "$OUT" "$DD"
LOG="$OUT/build.log"

if [[ -z "${KRITIK_SKIP_BUILD:-}" || ! -d "$APP" ]]; then
  echo "Stavím Mac Debug build ($COMMIT)..."
  (cd "$REPO" && "$XCODEGEN" generate >/dev/null) || { echo "xcodegen selhal"; exit 1; }
  (cd "$REPO" && xcodebuild -project Bombocut.xcodeproj -scheme Bombocut -configuration Debug \
      -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath "$DD" \
      CODE_SIGNING_ALLOWED=NO build) > "$LOG" 2>&1
  # (a failed build leaves the previous app in place: check the log, not just the file)
  if ! grep -q "BUILD SUCCEEDED" "$LOG" || [[ ! -x "$APP/Contents/MacOS/Bombocut" ]]; then
    echo "Build selhal, viz $LOG"; grep -E ": error:" "$LOG" | sort -u | head -20; exit 1
  fi
  # bez podpisu by macOS appku nespustil: ad hoc podpis jen na tomhle Macu
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1
fi

# domov appky v dočasné složce: z Plochy (kde leží BOMBOCUT) macOS appce videa číst nedovolí a demo projekt by nevznikl
HOMEDIR=$(mktemp -d "${TMPDIR:-/tmp}/bombocut-kritik.XXXXXX")
mkdir -p "$HOMEDIR/Documents/Media"
cp "$REPO"/art/store/footage/demo*.mp4 "$HOMEDIR/Documents/Media/" 2>/dev/null

INDEX="$OUT/index.md"
{
  echo "# KRITIK snímky $(date '+%Y-%m-%d %H:%M'), commit $COMMIT, jazyk $LANG_APP"
  echo
  echo "1 pixel = 1 bod obrazovky Macu. 13 = okno 1470 x 920 (Normální), 4k = okno 2560 x 1400 (Větší), setup = úvodní okno."
  echo
} > "$INDEX"

# snap <soubor> <šířka> <výška> <velikost ovládání> <popis> -- <argumenty appky>
snap() {
  local name=$1 w=$2 h=$3 size=$4 what=$5; shift 6
  local file="$OUT/$name.png"
  # KRITIK_MATCH=vzor: jen snímky, jejichž jméno vzoru odpovídá (např. "nastaveni|export")
  if [[ -n ${KRITIK_MATCH:-} && ! $name =~ ${KRITIK_MATCH} ]]; then return; fi
  rm -f "$file"
  # každý snímek začíná ze stejného čistého demo projektu (demo režimy projekt mění, např. "pro")
  if [[ -d "$HOMEDIR/pristine" ]]; then
    rm -rf "$HOMEDIR/Documents/Projects"; cp -R "$HOMEDIR/pristine" "$HOMEDIR/Documents/Projects"
  fi
  local envs=(--env "CFFIXED_USER_HOME=$HOMEDIR" --env "BOMBO_SNAP=$file" --env "BOMBO_SNAP_AFTER=9")
  if [[ $w != 0 ]]; then envs+=(--env "BOMBO_SNAP_SIZE=${w}x${h}" --env "BOMBO_SNAP_PX=$w"); fi
  local sizeArgs=()
  [[ $size != - ]] && sizeArgs=(-macControlSize "$size")
  open -n -W "${envs[@]}" "$APP" --args -AppleLanguages "($LANG_APP)" -uiMode pro "${sizeArgs[@]}" "$@" &
  local pid=$! t=0
  while kill -0 $pid 2>/dev/null && (( t < 60 )); do sleep 1; (( t++ )); done
  if kill -0 $pid 2>/dev/null; then
    pkill -f "$APP/Contents/MacOS/Bombocut"; wait $pid 2>/dev/null
  fi
  # úvodní okno (bez BOMBO_SNAP_SIZE) se ukládá v bodech appky: zmenšit na body obrazovky (x 0,77)
  if [[ -f "$file" && $w == 0 ]]; then
    local aw=$(sips -g pixelWidth "$file" | awk '/pixelWidth/{print $2}')
    sips --resampleWidth $(( aw * 77 / 100 )) "$file" >/dev/null 2>&1
  fi
  if [[ -f "$file" ]]; then
    local px=$(sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null | awk '/pixel/{printf "%s ", $2}')
    echo "- \`$name.png\` ($px px): $what" >> "$INDEX"
    # snímek editoru stejný jako domov = demo se neotevřelo
    local home="$OUT/${name%%-*}-01-domov.png"
    if [[ $name != *-01-domov && -f $home ]] && [[ $(md5 -q "$file") == $(md5 -q "$home") ]]; then
      echo "  - POZOR: STEJNÝ JAKO DOMOV, demo se neotevřelo" >> "$INDEX"; echo "  POZOR $name = domov"
    fi
    # macOS okno větší než displej zmenší (4K sada potřebuje displej aspoň 2560 x 1440 bodů)
    local ph=$(sips -g pixelHeight "$file" | awk '/pixelHeight/{print $2}')
    if [[ $w != 0 && $ph != $h ]]; then
      echo "  - POZOR: okno je jen ${w} x ${ph}, displej Macu je menší než ${w} x ${h} (Nastavení systému > Displeje)" >> "$INDEX"
    fi
    echo "  ok  $name"
  else
    echo "- \`$name.png\` CHYBÍ (snímek nevznikl): $what" >> "$INDEX"
    echo "  CHYBÍ $name"
  fi
}

# jedna sada obrazovek pro velikost okna
sada() {
  local p=$1 w=$2 h=$3 s=$4
  snap "$p-01-domov"            $w $h $s "Domovská obrazovka s projektem" -- -demo home
  snap "$p-02-editor"           $w $h $s "Editor bez výběru, workspace Média" -- -demo editor -macWorkspaceTab media
  snap "$p-03-vybrany-klip"     $w $h $s "Editor, vybraný klip (transform v náhledu)" -- -demo selected -macWorkspaceTab media
  snap "$p-04-ws-efekty"        $w $h $s "Workspace Efekty, vybraný klip" -- -demo selected -macWorkspaceTab effects
  snap "$p-04b-panel-efekty"    $w $h $s "Panel Efekty na vrstvě (1.5: víc efektů, Pořadí)" -- -demo layerfx -macWorkspaceTab effects
  snap "$p-04c-inspector-efekty" $w $h $s "Vlastnosti: sekce Autotune (zapnutý) a Efekty, dva efekty na klipu, záložka Efekty s kategoriemi" -- -demo clipfx -macWorkspaceTab effects
  snap "$p-04d-ws-zvuky"        $w $h $s "Workspace Zvuky (knihovna v2: kategorie s ikonami, skupiny)" -- -demo editor -macWorkspaceTab sounds
  snap "$p-05-ws-prechody"      $w $h $s "Workspace Přechody" -- -demo selected -macWorkspaceTab transitions
  snap "$p-06-ws-assety"        $w $h $s "Workspace Assety (prohlížeč)" -- -demo selected -macWorkspaceTab assets
  snap "$p-07-panel-text"       $w $h $s "Panel Text (nový text)" -- -demo text
  snap "$p-08-panel-titulky"    $w $h $s "Panel Titulky, záložka Text" -- -demo captions
  snap "$p-09-titulky-styl"     $w $h $s "Panel Titulky, záložka Styl" -- -demo captionstyle
  snap "$p-10-panel-adjust"     $w $h $s "Panel Úpravy (Adjust), klip s keyframy" -- -demo adjust
  snap "$p-11-panel-filtry"     $w $h $s "Panel Filtry" -- -demo filters
  snap "$p-12-panel-rychlost"   $w $h $s "Panel Rychlost s křivkou" -- -demo speed
  snap "$p-13-panel-zvuk"       $w $h $s "Panel Hlasitost klipu (Zvuk)" -- -demo volume
  snap "$p-14-nastaveni"        $w $h $s "Nastavení (z domovské obrazovky)" -- -demo settings
  snap "$p-15-export"           $w $h $s "Export" -- -demo export
  snap "$p-16-pro-projekt"      $w $h $s "Bohatý projekt: střihy, přechody, keyframy, titulky, texty, hudba" -- -demo pro
  # blok 26: kategorie lišty nástrojů rozbalená (Debug volba -macOpenCategory, jinak se otevírá najetím myši)
  snap "$p-17-kategorie-vzhled" $w $h $s "Lišta: vybraný klip, rozbalená kategorie Vzhled" -- -demo selected -macWorkspaceTab media -macOpenCategory look
  snap "$p-18-kategorie-zvuk"   $w $h $s "Lišta: bez výběru, rozbalená kategorie Zvuk" -- -demo editor -macWorkspaceTab media -macOpenCategory sound
  snap "$p-19-kategorie-text"   $w $h $s "Lišta: vybrané titulky, rozbalená kategorie Text a titulky" -- -demo captionsel -macOpenCategory text
  # blok 27: okno Najít funkci (Shift+Space)
  snap "$p-20-najit-nic"        $w $h $s "Najít funkci (Shift+Space), nic nevybrané" -- -demo find
  snap "$p-21-najit-klip"       $w $h $s "Najít funkci, vybraný klip" -- -demo findclip
  snap "$p-22-najit-klipy"      $w $h $s "Najít funkci, tři vybrané klipy (Shift+klik)" -- -demo findclips
  snap "$p-23-najit-hledani"    $w $h $s "Najít funkci, hledání \"prolin\" (bez diakritiky)" -- -demo findsearch
  snap "$p-24-najit-text"       $w $h $s "Najít funkci, vybraný text" -- -demo findtext
  snap "$p-25-najit-domov"      $w $h $s "Najít funkci na domovské obrazovce" -- -demo findhome
  # graf editor v timeline (blok 22, větev mac-tracks)
  snap "$p-26-animace"          $w $h $s "Pruh Animace pod klipem: keyframy, Velikost a Pozice X" -- -demo anim -macWorkspaceTab media
  snap "$p-27-animace-rychlost" $w $h $s "Pruh Animace: rychlostní křivka" -- -demo animspeed -macWorkspaceTab media
  # blok 29: Inspector vpravo, záložka Klip vlevo
  snap "$p-28-ws-klip"          $w $h $s "Workspace Klip (nástroje vybraného klipu), Inspector vpravo" -- -demo selected -macWorkspaceTab clip
  snap "$p-29-ws-klip-nic"      $w $h $s "Workspace Klip bez výběru, Inspector bez výběru" -- -demo editor -macWorkspaceTab clip
  snap "$p-30-media-dlazdice"   $w $h $s "Média jako dlaždice" -- -demo pro -macWorkspaceTab media -macMediaView tiles
  snap "$p-32-najit-sede"       $w $h $s "Najít funkci bez výběru, hledání \"vhs\": šedé položky s důvodem" -- -demo findgrey
  snap "$p-31-media-detaily"    $w $h $s "Média jako řádky s detaily, řazení podle názvu" -- -demo pro -macWorkspaceTab media -macMediaView details -macMediaSort name
  # blok 30: titulky stylem Punch v náhledu (srovnání s iPhonem), volba velikosti při prvním otevření projektu
  snap "$p-32-titulky-nahled"   $w $h $s "Titulky Punch v náhledu, bez panelu" -- -demo captionsframe -macWorkspaceTab media
  snap "$p-33-velikost"         $w $h $s "První otevření projektu: volba velikosti ovládání" -- -demo sizechoose -macWorkspaceTab media
  snap "$p-34-hudba"            $w $h $s "Workspace Hudba (blok 34), nic nevybrané" -- -demo editor -macWorkspaceTab music
}

# blok 30: úvodní obrazovky jedním stylem (domov, volba velikosti, celý úvod); 4K s Normální = nová výchozí velikost
uvod() {
  snap "uvod-13-domov"      1470 920 normal "Domov na 13\" MacBooku" -- -demo home
  snap "uvod-4k-domov"      2560 1400 normal "Domov na 4K monitoru (Normální)" -- -demo home
  snap "uvod-13-velikost"   1470 920 normal "První otevření projektu: volba velikosti" -- -demo sizechoose -macWorkspaceTab media
  snap "uvod-4k-velikost"   2560 1400 normal "Volba velikosti na 4K" -- -demo sizechoose -macWorkspaceTab media
  snap "setup-1-vitej"      0 0 - "Úvod 1: Vítej" -- -demo welcome
  snap "setup-2-rezim"      0 0 - "Úvod 2: Základní nebo Pokročilý" -- -demo uimode
  snap "setup-3-icloud"     0 0 - "Úvod 3: iCloud" -- -demo cloudsetup
  snap "setup-4-jazyky"     0 0 - "Úvod 4: jazyky titulků" -- -demo langsetup
  snap "setup-5-paywall"    0 0 - "Úvod 5: zkouška a nákup" -- -demo paywall
}

echo "Snímky do $OUT"
# zahřátí: první spuštění nového buildu je pomalé a demo projekt (3 klipy z art/store/footage) by nestihl vzniknout
hasProject() { ls "$HOMEDIR/Documents/Projects" 2>/dev/null | grep -q '\.json$'; }
for i in 1 2 3; do
  hasProject && break
  open -n -W --env "CFFIXED_USER_HOME=$HOMEDIR" --env "BOMBO_SNAP=$OUT/.warmup.png" --env "BOMBO_SNAP_AFTER=20" \
    "$APP" --args -AppleLanguages "($LANG_APP)" -demo home
done
rm -f "$OUT/.warmup.png"
hasProject && cp -R "$HOMEDIR/Documents/Projects" "$HOMEDIR/pristine"
if ! hasProject; then
  echo "POZOR: demo projekt nevznikl, editor na snímcích chybí"
  echo "POZOR: demo projekt nevznikl, snímky editoru ukazují jen domov. Neposílat kritikovi." >> "$INDEX"
fi
[[ -z $ONLY || $ONLY == 13 ]] && { echo "## 13\" MacBook (1470 x 920, Normální)" >> "$INDEX"; sada 13 1470 920 normal; echo >> "$INDEX"; }
[[ -z $ONLY || $ONLY == 4k ]] && { echo "## 4K monitor (2560 x 1400, Větší)" >> "$INDEX"; sada 4k 2560 1400 larger; echo >> "$INDEX"; }
if [[ $ONLY == uvod ]]; then
  echo "## Úvodní obrazovky (blok 30)" >> "$INDEX"; uvod
fi
if [[ -z $ONLY || $ONLY == setup ]]; then
  echo "## Úvod (malé okno, velikost si určuje appka)" >> "$INDEX"
  snap "setup-1-vitej"   0 0 - "Úvod: Vítej" -- -demo welcome
  snap "setup-2-jazyky"  0 0 - "Úvod: jazyky titulků" -- -demo langsetup
  snap "setup-3-rezim"   0 0 - "Úvod: Základní nebo Pokročilý" -- -demo uimode
  snap "setup-4-paywall" 0 0 - "Úvod: zkouška a nákup" -- -demo paywall
fi
rm -rf "$HOMEDIR"
echo "Hotovo: $OUT (seznam v index.md)"
