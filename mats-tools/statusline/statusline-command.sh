#!/bin/sh
# mats-tools status line — vendored single source of truth.
# Installed to ~/.claude/statusline-command.sh by the `machine-setup` agent.
#
# Self-adapting & portable: renders full-fidelity on capable terminals (256 color,
# UTF-8) and degrades cleanly elsewhere — ASCII glyphs when the locale is not UTF-8,
# no color when NO_COLOR/TERM=dumb. The only platform-specific call (file mtime) goes
# through the mtime() helper. Same file renders correctly on macOS, Linux, containers.
input=$(cat)

# --- Schalter je Segment -----------------------------------------------------
# ~/.claude/statusline.conf (schreibt LatexTerm, ⌘, → Statuszeile): eine Zeile je
# Schalter, `key=0|1`, `lines=1|2`. Fehlt die Datei = alles an, zweizeilig. Wird
# gelesen, nicht gesourct — aus einer Konfigdatei läuft hier kein Code. Claude Code
# rendert alle `refreshInterval` Sekunden neu, damit greift ein Umschalten live.
# `style=linie` (Standard: `farbig`) schaltet auf eine Akzentfarbe statt einer
# Farbe je Messwert um — Werte in normaler Vordergrundfarbe, Beschriftungen/
# Trenner/Symbole gedimmt, Mini-Balken in der einen Akzentfarbe, Rot bleibt
# Alarm (>=85% bzw. Git-Rückstand). `accent=` wählt die Akzentfarbe im
# Linie-Modus: 256er-Code (Standard 51 = Cyan), `#rrggbb` (Truecolor) oder
# `kachel` (Kachelfarbe der eigenen LatexTerm-Kachel, sonst 51); ohne Wirkung im
# Farbig-Modus. Nur im Linie-Modus: `wait=#rrggbb` färbt Werte ab 60 %,
# `alarm=#rrggbb` ersetzt das Alarm-Rot — Alarm steht dann als gefüllte Zelle
# (invertiert), damit er sich von einer roten Akzentfarbe unterscheidet.
O_DIR=1; O_GIT=1; O_MODEL=1; O_EFFORT=1; O_TIMER=1; O_CTX=1; O_LIMITS=1
O_FABLE=1; O_COST=1; O_MONTH=1; O_LOKAL=1; O_LINES=2
O_STYLE=farbig; O_ACCENT=51; O_WAIT=''; O_ALARM=''
conf="$HOME/.claude/statusline.conf"
if [ -f "$conf" ]; then
  while IFS='=' read -r k v; do
    case "$k" in
      style) case "$v" in linie|farbig) O_STYLE=$v ;; esac; continue ;;
      accent) case "$v" in kachel|\#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) O_ACCENT=$v ;;
                *[!0-9]*|'') ;; *) O_ACCENT=$v ;; esac; continue ;;
      wait|alarm) case "$v" in \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
                [ "$k" = wait ] && O_WAIT=$v || O_ALARM=$v ;; esac; continue ;;
    esac
    case "$v" in 0|1|2) ;; *) continue ;; esac
    case "$k" in
      dir) O_DIR=$v ;;     git) O_GIT=$v ;;       model) O_MODEL=$v ;;
      effort) O_EFFORT=$v ;; timer) O_TIMER=$v ;; ctx) O_CTX=$v ;;
      limits) O_LIMITS=$v ;; fable) O_FABLE=$v ;; cost) O_COST=$v ;;
      month) O_MONTH=$v ;;    lines) O_LINES=$v ;;
      lokal) O_LOKAL=$v ;;
    esac
  done < "$conf"
fi

# --- Fremd-Endpoint -----------------------------------------------------------
# Läuft die Session gegen etwas anderes als Anthropic (ANTHROPIC_BASE_URL: Ollama, ein
# Gateway), gelten weder die Abo-Limits noch Claude Codes Kostenschätzung — fremde Preise
# kennt es nicht. Dann: Limits, Fable-Abfrage und Kostensegment aus, und nichts davon ins
# Monats-Log. Wer die echten Zahlen hat, liefert sein Segment über STATUSLINE_EXTRA (unten).
FREMD=0
case "${ANTHROPIC_BASE_URL:-}" in
  ''|*api.anthropic.com*) ;;
  *) FREMD=1; O_LIMITS=0; O_FABLE=0; O_COST=0; O_MONTH=0 ;;
esac

model=$(echo "$input" | jq -r '.model.display_name // "Unknown"')
effort=$(echo "$input" | jq -r '.effort.level // empty')
cwd=$(echo "$input" | jq -r '.workspace.current_dir // .cwd // ""')
dir=$(basename "$cwd")

# --- terminal capability detection (degrade only on clear signals) -----------
# Default to full fidelity; step down only when a limitation is positively detected,
# so capable terminals (xterm-256color + UTF-8) never regress.
COLOR=1
{ [ -n "${NO_COLOR:-}" ] || [ "${TERM:-}" = "dumb" ]; } && COLOR=0
case "${LC_ALL:-}${LC_CTYPE:-}${LANG:-}" in
  *UTF-8*|*utf-8*|*UTF8*|*utf8*) UNICODE=1 ;;
  *) UNICODE=0 ;;
esac

# --- glyph set (UTF-8 vs ASCII fallback) -------------------------------------
if [ "$UNICODE" = 1 ]; then
  G_FILL='█'; G_EMPTY='░'; G_SEP='·'; G_BR='⎇'; G_REL='⟳'
  G_D='Δ'; G_SUM='Σ'; G_OK='✓'; G_NORE='∅'; G_EUR='€'; G_DOWN='↓'
else
  G_FILL='#'; G_EMPTY='-'; G_SEP='|'; G_BR='br'; G_REL='~'
  G_D='d'; G_SUM='sum'; G_OK='ok'; G_NORE='no'; G_EUR='EUR'; G_DOWN='v'
fi

# --- per-metric identity colors (256-color) ----------------------------------
CTX_C='\033[38;5;51m'    # bright cyan   -> context window
H5_C='\033[38;5;214m'    # vivid orange  -> 5-hour limit
D7_C='\033[38;5;171m'    # vivid violet  -> 7-day limit
FAB_C='\033[38;5;205m'   # pink          -> Fable weekly limit (scoped)
GIT_C='\033[38;5;77m'    # green         -> branch / insertions
DIFF_C='\033[38;5;220m'  # yellow        -> pending diff vs remote
DEL_C='\033[38;5;203m'   # soft red      -> deletions
COST_C='\033[38;5;120m'  # mint green    -> session cost ($)
TIME_C='\033[38;5;111m'  # soft blue     -> session timer
ALERT='\033[1;38;5;196m' # bold red  -> critical override (>=85%)
MODEL_C='\033[1;36m'     # bold cyan -> model name
DIM='\033[2m'
RST='\033[0m'
# `#rrggbb` -> Truecolor-Vordergrund-Sequenz
tc_fg() { h=${1#\#}; printf '\033[38;2;%d;%d;%dm' "0x$(echo "$h" | cut -c1-2)" "0x$(echo "$h" | cut -c3-4)" "0x$(echo "$h" | cut -c5-6)"; }
# accent=kachel: Kachelfarbe der eigenen LatexTerm-Kachel (list-panes --json, ~10 ms)
if [ "$O_ACCENT" = kachel ]; then
  O_ACCENT=51
  if [ -n "${LATEXTERM_PANE_ID:-}" ] && command -v latexterm >/dev/null 2>&1; then
    a=$(latexterm list-panes --json 2>/dev/null | jq -r --arg id "$LATEXTERM_PANE_ID" '.panes[]? | select(.id == $id) | .accent // empty' 2>/dev/null)
    case "$a" in \#??????) O_ACCENT=$a ;; esac
  fi
fi
case "$O_ACCENT" in
  \#*) ACCENT_C=$(tc_fg "$O_ACCENT") ;;
  *)   ACCENT_C="\033[38;5;${O_ACCENT}m" ;;  # linie-Modus: einzige Akzentfarbe (Mini-Balken)
esac
WAIT_C=''

# style=linie: eine Akzentfarbe statt einer Farbe je Messwert. Balkenfarben
# (über hue()) werden zur Akzentfarbe, reine Textfarben (Branch, Diff-Zahlen,
# Kosten, Zeit, Modell) fallen auf die normale Vordergrundfarbe (''); Rot bleibt
# Alarm (>=85%, Git-Rückstand — beide weiterhin über $ALERT, unverändert).
if [ "$O_STYLE" = linie ]; then
  CTX_C="$ACCENT_C"; H5_C="$ACCENT_C"; D7_C="$ACCENT_C"; FAB_C="$ACCENT_C"
  GIT_C=''; DIFF_C=''; DEL_C=''; COST_C=''; TIME_C=''; MODEL_C=''
  [ -n "$O_WAIT" ] && WAIT_C=$(tc_fg "$O_WAIT")
  # eigenes Alarm-Rot: Balken in der Farbe, Werte als gefüllte Zelle (Farbe + invertiert)
  if [ -n "$O_ALARM" ]; then ALERT_BAR="\033[1m$(tc_fg "$O_ALARM")"; ALERT="${ALERT_BAR}\033[7m"; fi
fi
ALERT_BAR=${ALERT_BAR:-$ALERT}

# strip all color when the terminal can't be trusted with it (output stays readable)
if [ "$COLOR" = 0 ]; then
  CTX_C=''; H5_C=''; D7_C=''; FAB_C=''; GIT_C=''; DIFF_C=''; DEL_C=''
  COST_C=''; TIME_C=''; ALERT=''; MODEL_C=''; DIM=''; RST=''; ACCENT_C=''
  WAIT_C=''; ALERT_BAR=''
fi

# portable file mtime (epoch): detect stat variant once, then never mix them.
# A `BSD || GNU` one-liner is unsafe — GNU `stat -f` prints a filesystem block
# to stdout before failing, which then concatenates with the fallback's epoch.
if stat -c %Y . >/dev/null 2>&1; then
  mtime() { stat -c %Y "$1" 2>/dev/null || echo 0; }   # GNU coreutils (Linux)
else
  mtime() { stat -f %m "$1" 2>/dev/null || echo 0; }   # BSD stat (macOS)
fi

# pick identity color, or red alert when value is critical
hue() { if [ "$1" -ge 85 ]; then printf '%b' "$ALERT_BAR"; else printf '%b' "$2"; fi; }

# text color for a value that also has a bar (hue()'d) next to it: same alert
# threshold as hue(), but style=linie drops the non-alert case to normal
# foreground instead of the identity color (the bar keeps the accent color via
# hue()); style=farbig keeps text == bar color as before ($2 = identity color).
valc() { if [ "$1" -ge 85 ]; then printf '%b' "$ALERT"; elif [ "$O_STYLE" = linie ]; then
  if [ "$1" -ge 60 ]; then printf '%b' "$WAIT_C"; else printf '%b' ''; fi; else printf '%b' "$2"; fi; }

# compact "time until" from a unix epoch -> e.g. 2h13m, 45m, 5d3h
reltime() {
  now=$(date +%s)
  diff=$(( $1 - now ))
  [ "$diff" -lt 0 ] && diff=0
  d=$(( diff / 86400 )); h=$(( (diff % 86400) / 3600 )); m=$(( (diff % 3600) / 60 ))
  if   [ "$d" -gt 0 ]; then printf '%dd%dh' "$d" "$h"
  elif [ "$h" -gt 0 ]; then printf '%dh%dm' "$h" "$m"
  else                      printf '%dm' "$m"
  fi
}

# mini bar: $1=percent  $2=color  -> e.g. ███░░░░░ (or ###----- on ASCII terminals)
bar() {
  total=8
  filled=$(( ($1 * total + 50) / 100 ))
  [ "$filled" -gt "$total" ] && filled=$total
  empty=$(( total - filled ))
  out=""
  i=0; while [ "$i" -lt "$filled" ]; do out="${out}${G_FILL}"; i=$((i+1)); done
  rest=""
  i=0; while [ "$i" -lt "$empty" ];  do rest="${rest}${G_EMPTY}"; i=$((i+1)); done
  printf '%b%s%b%s%b' "$2" "$out" "$DIM" "$rest" "$RST"
}

sep="${DIM}  ${G_SEP}  ${RST}"

# --- context window ----------------------------------------------------------
used=$(echo "$input" | jq -r '.context_window.used_percentage // empty')
ctx_str=""
if [ "$O_CTX" = 0 ]; then
  :
elif [ -n "$used" ]; then
  used_int=$(printf '%.0f' "$used")
  c=$(hue "$used_int" "$CTX_C"); tc=$(valc "$used_int" "$CTX_C")
  ctx_str="${DIM}ctx${RST} $(bar "$used_int" "$c") ${tc}${used_int}%${RST}"
else
  empty_bar=""; i=0; while [ "$i" -lt 8 ]; do empty_bar="${empty_bar}${G_EMPTY}"; i=$((i+1)); done
  ctx_str="${DIM}ctx ${empty_bar} --${RST}"
fi

# --- rate limits (Claude.ai subscription) ------------------------------------
five_pct=$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty')
week_pct=$(echo "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty')
five_rst=$(echo "$input" | jq -r '.rate_limits.five_hour.resets_at // empty')
week_rst=$(echo "$input" | jq -r '.rate_limits.seven_day.resets_at // empty')
limits_str=""
[ "$O_LIMITS" = 0 ] && five_pct="" && week_pct=""
if [ -n "$five_pct" ]; then
  v=$(printf '%.0f' "$five_pct"); c=$(hue "$v" "$H5_C"); tc=$(valc "$v" "$H5_C")
  r=""; [ -n "$five_rst" ] && r=" ${DIM}${G_REL}$(reltime "$five_rst")${RST}"
  limits_str="${sep}${DIM}5h${RST} ${tc}${v}%${RST}${r}"
fi
if [ -n "$week_pct" ]; then
  v=$(printf '%.0f' "$week_pct"); c=$(hue "$v" "$D7_C"); tc=$(valc "$v" "$D7_C")
  r=""; [ -n "$week_rst" ] && r=" ${DIM}${G_REL}$(reltime "$week_rst")${RST}"
  limits_str="${limits_str}  ${DIM}7d${RST} ${tc}${v}%${RST}${r}"
fi

# --- Fable-Wochenlimit (eigener Zähler, nicht Teil von seven_day) -------------
# Claude Code reicht das modell-gescopte Wochenlimit (limits[].kind ==
# "weekly_scoped") nicht ins Statusline-JSON durch — die Desktop-App holt es vom
# OAuth-Usage-Endpoint. Gleicher Weg hier, entkoppelt vom Rendern: der Render-
# Pfad liest nur den Datei-Cache; ist der älter als 60 s, refresht ein Hinter-
# grund-Fetch (Token aus Keychain auf macOS, sonst ~/.claude/.credentials.json).
# Liefert der Endpoint kein weekly_scoped mehr (Aktion vorbei), wird lim=null
# gecacht und der Badge verschwindet von selbst. Kein Reset-Countdown: resets_at
# ist identisch mit dem 7d-Fenster daneben. Intervall 300 s: das Endpoint
# rate-limitet (429) — seltener fragen heißt seltener scheitern, und ein
# Wochenlimit ändert sich ohnehin langsam.
fable_cache="$HOME/.claude/.fable-limit.json"
if [ "$O_FABLE" = 1 ] && [ $(( $(date +%s) - $(mtime "$fable_cache") )) -gt 300 ]; then
  touch "$fable_cache" 2>/dev/null   # Drossel: max. ein Fetch-Versuch pro Intervall
  (
    if [ -f "$HOME/.claude/.credentials.json" ]; then
      tok=$(jq -r '.claudeAiOauth.accessToken // empty' "$HOME/.claude/.credentials.json" 2>/dev/null)
    else
      tok=$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null \
            | jq -r '.claudeAiOauth.accessToken // empty')
    fi
    # Cache nur bei valider Antwort ersetzen: select(.limits) filtert Fehler-JSON
    # (Rate-Limit, Auth) weg, [ -s ] fängt leere curl-Ausgabe (Timeout) ab —
    # sonst bliebe der alte Stand stehen statt den Badge fälschlich auszublenden.
    [ -n "$tok" ] && curl -s --max-time 3 'https://api.anthropic.com/api/oauth/usage' \
        -H "Authorization: Bearer $tok" -H 'anthropic-beta: oauth-2025-04-20' 2>/dev/null \
      | jq -c 'select(.limits != null)
               | {ts: now|floor, lim: ([.limits[] | select(.kind=="weekly_scoped")][0])}' \
        > "${fable_cache}.tmp" 2>/dev/null \
      && [ -s "${fable_cache}.tmp" ] \
      && mv "${fable_cache}.tmp" "$fable_cache" 2>/dev/null
  ) >/dev/null 2>&1 &
fi
fable_pct=""
if [ "$O_FABLE" = 1 ] && [ -s "$fable_cache" ]; then
  f_ts=$(jq -r '.ts // 0' "$fable_cache" 2>/dev/null)
  # Zahlen älter als 30 min verwerfen (Fetch schlägt dauerhaft fehl) -> nie lügen
  [ "${f_ts:-0}" -gt 0 ] 2>/dev/null && [ $(( $(date +%s) - f_ts )) -lt 1800 ] \
    && fable_pct=$(jq -r '.lim.percent // empty' "$fable_cache" 2>/dev/null)
fi
if [ -n "$fable_pct" ]; then
  v=$(printf '%.0f' "$fable_pct"); c=$(hue "$v" "$FAB_C"); tc=$(valc "$v" "$FAB_C")
  limits_str="${limits_str}  ${DIM}F5${RST} ${tc}${v}%${RST}"
fi

# --- Limit-Log (Abo-Statistik) -----------------------------------------------
# Hängt max. 1x/min eine Zeile an ~/.claude/limit-log/<Monat>.tsv an, unabhängig
# davon, ob die Anzeige an ist: epoch, 5h-%, 5h-Reset, 7d-%, 7d-Reset, Fable-%.
# Auswertung: statusline/limit-stats.sh (reicht ein kleineres Abo?). Nur lokal.
if [ -n "$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty')" ]; then
  lim_log="$HOME/.claude/limit-log/$(date +%Y-%m).tsv"
  if [ $(( $(date +%s) - $(mtime "$lim_log") )) -ge 60 ]; then
    mkdir -p "${lim_log%/*}" 2>/dev/null
    echo "$input" | jq -r --arg f "${fable_pct:-}" '[(now|floor),
        .rate_limits.five_hour.used_percentage, (.rate_limits.five_hour.resets_at // ""),
        (.rate_limits.seven_day.used_percentage // ""), (.rate_limits.seven_day.resets_at // ""),
        $f] | @tsv' >> "$lim_log" 2>/dev/null
  fi
fi

# --- session cost (Anthropic-Token diese Session, in EUR) --------------------
cost_raw=$(echo "$input" | jq -r '.cost.total_cost_usd // empty')
cost_str=""
# Monats-Log immer pflegen (sonst fehlen der Summe die Sessions mit ausgeblendeter Anzeige)
session_id=$(echo "$input" | jq -r '.session_id // empty')
logdir="$HOME/.claude/cost-log/$(date +%Y-%m)"
if [ "$FREMD" = 0 ] && [ -n "$cost_raw" ] && [ -n "$session_id" ]; then
  mkdir -p "$logdir" 2>/dev/null
  echo "$cost_raw" > "$logdir/$session_id" 2>/dev/null
fi
if [ "$O_COST" = 1 ] && [ -n "$cost_raw" ]; then
  # USD->EUR Kurs: max. 1x/Tag holen, lokal cachen; offline -> Fallback
  rate_cache="$HOME/.claude/.usd_eur_rate"
  rate=""
  if [ -f "$rate_cache" ]; then
    age=$(( $(date +%s) - $(mtime "$rate_cache") ))
    [ "$age" -lt 86400 ] && rate=$(cat "$rate_cache" 2>/dev/null)
  fi
  if [ -z "$rate" ]; then
    rate=$(curl -s --max-time 1 'https://open.er-api.com/v6/latest/USD' 2>/dev/null | jq -r '.rates.EUR // empty')
    [ -z "$rate" ] && rate=0.86   # Fallback, falls offline
    echo "$rate" > "$rate_cache" 2>/dev/null
  fi
  cost_fmt=$(awk "BEGIN{printf \"%.2f\", $cost_raw * $rate}")
  cost_str="${sep}${COST_C}${cost_fmt}${G_EUR}${RST}"

  # Monats-Summe: alle Sessions des Monats aufaddieren (je Datei der letzte Stand).
  if [ "$O_MONTH" = 1 ] && [ -n "$session_id" ]; then
    month_usd=$(cat "$logdir"/* 2>/dev/null | awk '{s+=$1} END{printf "%.4f", s+0}')
    month_eur=$(awk "BEGIN{printf \"%.2f\", $month_usd * $rate}")
    cost_str="${cost_str} ${DIM}${G_SUM}${month_eur}${G_EUR}${RST}"
  fi
fi

# --- Session-Timer (Laufzeit dieser Claude-Code-Instanz) ---------------------
# Max. 2 Ziffern, Einheit skaliert mit: 0-59s -> 1.0-9.9m -> 10-59m -> 1.0-9.9h -> 10-99h.
dur_ms=$(echo "$input" | jq -r '.cost.total_duration_ms // empty')
time_str=""
if [ "$O_TIMER" = 1 ] && [ -n "$dur_ms" ]; then
  secs=$(( $(printf '%.0f' "$dur_ms") / 1000 ))
  if   [ "$secs" -lt 60 ];    then t="${secs}s"
  elif [ "$secs" -lt 600 ];   then
    tenths=$(( secs / 6 ))     # Zehntelminuten, abgeschnitten -> nie "10.0m"
    t="$(( tenths / 10 )).$(( tenths % 10 ))m"
  elif [ "$secs" -lt 3600 ];  then t="$(( secs / 60 ))m"
  elif [ "$secs" -lt 36000 ]; then
    tenths=$(( secs / 360 ))   # Zehntelstunden, abgeschnitten -> nie "10.0h"
    t="$(( tenths / 10 )).$(( tenths % 10 ))h"
  else                             t="$(( secs / 3600 ))h"
  fi
  time_str="${sep}${TIME_C}${t}${RST}"
fi

# --- git: lokaler Stand vs. letzter Push (upstream) --------------------------
git_str=""
if [ "$O_GIT" = 1 ] && [ -n "$cwd" ] && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
  [ -z "$branch" ] && branch=$(git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
  git_str="${sep}${GIT_C}${G_BR} ${branch}${RST}"

  if git -C "$cwd" rev-parse --abbrev-ref @{u} >/dev/null 2>&1; then
    # Remote-Refs frisch halten: Hintergrund-Fetch, gedrosselt (Default 15 min).
    # Per-Repo übersteuerbar: `git config statusline.fetch-interval <sekunden>`
    # (z. B. 120 für aktive Kollab-Repos). Drosselung über Marker-Datei, kein
    # Credential-Prompt (GIT_TERMINAL_PROMPT=0), damit nichts hängen bleibt.
    gitdir=$(git -C "$cwd" rev-parse --absolute-git-dir 2>/dev/null)
    if [ -n "$gitdir" ]; then
      fetch_interval=$(git -C "$cwd" config --get statusline.fetch-interval 2>/dev/null)
      case "$fetch_interval" in ''|*[!0-9]*) fetch_interval=900 ;; esac
      fetch_marker="$gitdir/statusline-fetch"
      if [ $(( $(date +%s) - $(mtime "$fetch_marker") )) -gt "$fetch_interval" ]; then
        touch "$fetch_marker" 2>/dev/null
        GIT_TERMINAL_PROMPT=0 git -C "$cwd" fetch --quiet >/dev/null 2>&1 &
      fi
    fi

    # ahead/behind gegen Upstream (rein lokal, billig): left = nur-Upstream-Commits
    set -- $(git -C "$cwd" rev-list --left-right --count "@{u}...HEAD" 2>/dev/null)
    behind=${1:-0}

    # diff der getrackten Dateien gegen die Merge-Basis mit Upstream
    #   = ungepushte Commits + uncommittete Änderungen in einem —
    #   Upstream-Neuerungen zählen nicht hinein (die zeigt ↓ separat)
    diffbase=$(git -C "$cwd" merge-base HEAD "@{u}" 2>/dev/null)
    [ -z "$diffbase" ] && diffbase="@{u}"
    shortstat=$(git -C "$cwd" diff --shortstat "$diffbase" 2>/dev/null)
    files=$(echo "$shortstat"   | grep -oE '[0-9]+ file'      | grep -oE '[0-9]+')
    ins=$(echo "$shortstat"     | grep -oE '[0-9]+ insertion' | grep -oE '[0-9]+')
    del=$(echo "$shortstat"     | grep -oE '[0-9]+ deletion'  | grep -oE '[0-9]+')
    untracked=$(git -C "$cwd" ls-files --others --exclude-standard 2>/dev/null | wc -l | tr -d ' ')
    files=${files:-0}; ins=${ins:-0}; del=${del:-0}; untracked=${untracked:-0}

    [ "$behind" -gt 0 ] && git_str="${git_str} ${ALERT}${G_DOWN}${behind}${RST}"

    if [ "$files" -eq 0 ] && [ "$untracked" -eq 0 ]; then
      [ "$behind" -eq 0 ] && git_str="${git_str} ${DIM}${G_OK} synced${RST}"
    else
      git_str="${git_str} ${DIFF_C}${G_D}${files}${RST} ${GIT_C}+${ins}${RST}${DIM}/${RST}${DEL_C}-${del}${RST}"
      [ "$untracked" -gt 0 ] && git_str="${git_str} ${DIM}+${untracked} neu${RST}"
    fi
  else
    git_str="${git_str} ${DIM}${G_NORE} remote${RST}"
  fi
fi

# --- Lokal-Modus (Claude Code gegen Ollama; claude-werkstatt/lokal) ----------
# Erkennt sich an der geerbten Base-URL (Port 11434). Zeigt Modell, CPU-Last der
# Ollama-Prozesse, RAM des geladenen Modells und Tok/s der letzten Antwort
# (Transcript: Output-Tokens geteilt durch das Fenster zum Vorgänger-Eintrag —
# enthält den Prompt-Eval, ist also eine leicht konservative Näherung).
lokal_str=""
case "${ANTHROPIC_BASE_URL:-}" in *11434*)
  if [ "$O_LOKAL" = 1 ]; then
    if [ "$UNICODE" = 1 ]; then l_g='🦙'; else l_g='lokal'; fi
    l_model="${ANTHROPIC_MODEL:-?}"; l_model="${l_model#lokal-}"
    l_cpu=$(ps -Ao pcpu,comm 2>/dev/null | awk 'tolower($0) ~ /ollama/ {s+=$1} END{printf "%.0f", s+0}')
    l_ram=$(ollama ps 2>/dev/null | awk 'NR==2 {print $3" "$4}')
    l_tok=""
    tp=$(echo "$input" | jq -r '.transcript_path // empty')
    if [ -n "$tp" ] && [ -f "$tp" ]; then
      l_tok=$(tail -n 40 "$tp" 2>/dev/null | jq -rs '
        def ts($x): $x.timestamp | sub("\\.[0-9]+";"") | fromdateiso8601;
        [ .[] | select(.timestamp?) ] as $e
        | ($e | to_entries | [ .[] | select((.value.message.usage.output_tokens? // 0) > 4) ] | last) as $a
        | if ($a == null or $a.key == 0) then empty else
            (ts($a.value) - ts($e[$a.key-1])) as $d
            | if $d > 0 then (($a.value.message.usage.output_tokens / $d) + 0.5 | floor | tostring) else empty end
          end' 2>/dev/null)
    fi
    lokal_str="${sep}${H5_C}${l_g}${RST} ${MODEL_C}${l_model}${RST}"
    [ -n "$l_cpu" ] && [ "$l_cpu" != 0 ] && lokal_str="${lokal_str} ${DIM}cpu${RST} ${l_cpu}%"
    [ -n "$l_ram" ] && lokal_str="${lokal_str} ${DIM}ram${RST} ${l_ram}"
    [ -n "$l_tok" ] && lokal_str="${lokal_str} ${COST_C}${l_tok}${RST} ${DIM}tok/s${RST}"
  fi
;; esac

# --- Zusatz-Segment (STATUSLINE_EXTRA) ---------------------------------------
# Ein Befehl aus der Umgebung der Session: bekommt das Statusline-JSON auf stdin und
# druckt ein fertiges Segment (eine Zeile, Farben selbst, NO_COLOR beachten). Es hängt
# hinten an Zeile 2. Leer oder Fehler = kein Segment.
extra_str=""
if [ -n "${STATUSLINE_EXTRA:-}" ]; then
  extra_str=$(printf '%s' "$input" | sh -c "$STATUSLINE_EXTRA" 2>/dev/null | head -n 1)
  [ -n "$extra_str" ] && extra_str="${sep}${extra_str}"
fi

# --- Schnappschuss je Session (für andere Anzeigen, z. B. eine Handy-Seite) -----
# Modell, Effort, Kontext-% und Kosten dieser Session als kleine JSON-Datei; höchstens alle 10 s neu.
# ~/.cache/claude-statusline/<session_id>.json — nur lokal, nichts verlässt den Rechner.
snap_id=$(echo "$input" | jq -r '.session_id // empty')
if [ -n "$snap_id" ]; then
  snap="$HOME/.cache/claude-statusline/$snap_id.json"
  if [ $(( $(date +%s) - $(mtime "$snap") )) -ge 10 ]; then
    mkdir -p "${snap%/*}" 2>/dev/null
    echo "$input" | jq -c '{ts: (now|floor), model: (.model.display_name // null), effort: (.effort.level // null),
        ctx: (.context_window.used_percentage // null), cost_usd: (.cost.total_cost_usd // null)}' \
      > "$snap.tmp" 2>/dev/null && mv "$snap.tmp" "$snap" 2>/dev/null
  fi
fi

# --- render ------------------------------------------------------------------
# Jedes Segment trägt seinen Trenner vorn; am Zeilenanfang wird er abgeschnitten.
# Zeile 1: Verzeichnis / Git / Modell (+ Effort) / Session-Timer
# Zeile 2: Kontext / Limits / Kosten / Zusatz — oder alles in einer Zeile (lines=1).
dir_str=""; [ "$O_DIR" = 1 ] && dir_str="${sep}${DIM}${dir}${RST}"
model_str=""
if [ "$O_MODEL" = 1 ]; then
  model_str="${sep}${MODEL_C}${model}${RST}"
  [ "$O_EFFORT" = 1 ] && [ -n "$effort" ] && model_str="${model_str} ${MODEL_C}${effort}${RST}"
fi
[ -n "$ctx_str" ] && ctx_str="${sep}${ctx_str}"
line1="${dir_str}${git_str}${model_str}${time_str}"
line2="${ctx_str}${lokal_str}${limits_str}${cost_str}${extra_str}"
if [ "$O_LINES" = 1 ]; then
  all="${line1}${line2}"
  printf '%b\n' "${all#"$sep"}"
else
  [ -n "$line1" ] && printf '%b\n' "${line1#"$sep"}"
  [ -n "$line2" ] && printf '%b\n' "${line2#"$sep"}"
fi
