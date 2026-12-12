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

# --- Zeit & Cache-Verzeichnis (einmalig) -------------------------------------
if [ -n "${STATUSLINE_NOW:-}" ]; then
  NOW=$STATUSLINE_NOW
  YM=${STATUSLINE_YM:-$(date +%Y-%m)}
else
  set -- $(date '+%s %Y-%m')
  NOW=$1; YM=$2
fi

CACHE_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline"
CACHE_OK=0
if [ -d "$CACHE_ROOT" ] || mkdir -p "$CACHE_ROOT" 2>/dev/null; then
  [ -w "$CACHE_ROOT" ] && CACHE_OK=1
fi

# --- Alle JSON-Felder in einem einzigen jq-Aufruf (@sh: leere Felder sicher) --
model=Unknown; effort=''; cwd=''; used=''; five_pct=''; week_pct=''
five_rst=''; week_rst=''; cost_raw=''; session_id=''; dur_ms=''; tp=''
_jq_out=$(printf '%s' "$input" | jq -r '
  @sh "model=\(.model.display_name // "Unknown")",
  @sh "effort=\(.effort.level // "")",
  @sh "cwd=\(.workspace.current_dir // .cwd // "")",
  @sh "used=\(.context_window.used_percentage // "")",
  @sh "five_pct=\(.rate_limits.five_hour.used_percentage // "")",
  @sh "week_pct=\(.rate_limits.seven_day.used_percentage // "")",
  @sh "five_rst=\(.rate_limits.five_hour.resets_at // "")",
  @sh "week_rst=\(.rate_limits.seven_day.resets_at // "")",
  @sh "cost_raw=\(.cost.total_cost_usd // "")",
  @sh "session_id=\(.session_id // "")",
  @sh "dur_ms=\(.cost.total_duration_ms // "")",
  @sh "tp=\(.transcript_path // "")"
' 2>/dev/null)
[ -n "$_jq_out" ] && eval "$_jq_out"
unset _jq_out

case "$cwd" in
  '') dir='' ;;
  /)  dir='/' ;;
  *)  dir="${cwd%/}"; dir="${dir##*/}"; [ -z "$dir" ] && dir='/' ;;
esac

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
  G_D='Δ'; G_SUM='Σ'; G_OK='✓'; G_NORE='∅'; G_EUR='€'; G_DOWN='↓'; G_UP='↑'
else
  G_FILL='#'; G_EMPTY='-'; G_SEP='|'; G_BR='br'; G_REL='~'
  G_D='d'; G_SUM='sum'; G_OK='ok'; G_NORE='no'; G_EUR='EUR'; G_DOWN='v'; G_UP='^'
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

# `#rrggbb` -> Truecolor-Vordergrund-Sequenz (ohne Forks)
tc_fg() {
  _h=${1#\#}
  _r=${_h%????}; _gb=${_h#??}; _g=${_gb%??}; _b=${_gb#??}
  _R_TC=$(printf '\033[38;2;%d;%d;%dm' "0x$_r" "0x$_g" "0x$_b")
}

WAIT_C=''
# style=linie: eine Akzentfarbe statt einer Farbe je Messwert. `accent=kachel`
# wird nur im Linie-Modus abgefragt und 15 s gecacht — im Farbig-Modus bleibt
# LatexTerms Main Thread komplett unberührt.
if [ "$O_STYLE" = linie ]; then
  if [ "$O_ACCENT" = kachel ]; then
    O_ACCENT=51
    if [ -n "${LATEXTERM_PANE_ID:-}" ] && command -v latexterm >/dev/null 2>&1; then
      _ac_file="$CACHE_ROOT/accent-${LATEXTERM_PANE_ID}.cache"
      _ac_val=""
      if [ "$CACHE_OK" = 1 ] && [ -r "$_ac_file" ]; then
        { read -r _ac_ts; read -r _ac_val; } < "$_ac_file" 2>/dev/null
        case "$_ac_ts" in ''|*[!0-9]*) _ac_ts=0 ;; esac
        [ $(( NOW - _ac_ts )) -ge 15 ] && _ac_val=""
      fi
      if [ -z "$_ac_val" ]; then
        _ac_val=$(latexterm list-panes --json 2>/dev/null | jq -r --arg id "$LATEXTERM_PANE_ID" '.panes[]? | select(.id == $id) | .accent // empty' 2>/dev/null)
        if [ "$CACHE_OK" = 1 ]; then
          printf '%s\n%s\n' "$NOW" "${_ac_val:-none}" > "${_ac_file}.tmp.$$" 2>/dev/null \
            && mv "${_ac_file}.tmp.$$" "$_ac_file" 2>/dev/null
        fi
      fi
      case "$_ac_val" in \#??????) O_ACCENT=$_ac_val ;; esac
    fi
  fi
  case "$O_ACCENT" in
    \#*) tc_fg "$O_ACCENT"; ACCENT_C=$_R_TC ;;
    *)   ACCENT_C="\033[38;5;${O_ACCENT}m" ;;
  esac
  CTX_C="$ACCENT_C"; H5_C="$ACCENT_C"; D7_C="$ACCENT_C"; FAB_C="$ACCENT_C"
  GIT_C=''; DIFF_C=''; DEL_C=''; COST_C=''; TIME_C=''; MODEL_C=''
  if [ -n "$O_WAIT" ]; then tc_fg "$O_WAIT"; WAIT_C=$_R_TC; fi
  # eigenes Alarm-Rot: Balken in der Farbe, Werte als gefüllte Zelle (Farbe + invertiert)
  if [ -n "$O_ALARM" ]; then tc_fg "$O_ALARM"; ALERT_BAR="\033[1m${_R_TC}"; ALERT="${ALERT_BAR}\033[7m"; fi
fi
ALERT_BAR=${ALERT_BAR:-$ALERT}

# strip all color when the terminal can't be trusted with it (output stays readable)
if [ "$COLOR" = 0 ]; then
  CTX_C=''; H5_C=''; D7_C=''; FAB_C=''; GIT_C=''; DIFF_C=''; DEL_C=''
  COST_C=''; TIME_C=''; ALERT=''; MODEL_C=''; DIM=''; RST=''; ACCENT_C=''
  WAIT_C=''; ALERT_BAR=''
fi

# portable file mtime (epoch): lazy probe once, then never mix GNU/BSD stat.
# A `BSD || GNU` one-liner is unsafe — GNU `stat -f` prints a filesystem block
# to stdout before failing, which then concatenates with the fallback's epoch.
_STAT_MODE=""
mtime_into() {
  if [ -z "$_STAT_MODE" ]; then
    if stat -c %Y . >/dev/null 2>&1; then _STAT_MODE=gnu; else _STAT_MODE=bsd; fi
  fi
  if [ "$_STAT_MODE" = gnu ]; then
    _R_MT=$(stat -c %Y "$1" 2>/dev/null || echo 0)
  else
    _R_MT=$(stat -f %m "$1" 2>/dev/null || echo 0)
  fi
}

# Zahl auf nächste Ganzzahl runden ohne Subshell-Fork (setzt _R_INT)
round_int() {
  _v=$1
  case "$_v" in
    *.*)
      _whole=${_v%%.*}
      [ -z "$_whole" ] && _whole=0
      _frac=${_v#*.}
      _d1=${_frac%"${_frac#?}"}
      case "$_d1" in [5-9]) _R_INT=$(( _whole + 1 )) ;; *) _R_INT=$_whole ;; esac ;;
    *) _R_INT=${_v:-0} ;;
  esac
}

# pick identity color, or red alert when value is critical (ohne Fork -> _R_HUE)
hue() { if [ "$1" -ge 85 ]; then _R_HUE="$ALERT_BAR"; else _R_HUE="$2"; fi; }

# text color for a value that also has a bar (ohne Fork -> _R_VALC)
valc() {
  if [ "$1" -ge 85 ]; then _R_VALC="$ALERT"
  elif [ "$O_STYLE" = linie ]; then
    if [ "$1" -ge 60 ]; then _R_VALC="$WAIT_C"; else _R_VALC=''; fi
  else _R_VALC="$2"; fi
}

# compact "time until" from a unix epoch -> e.g. 2h13m, 45m, 5d3h (ohne Fork -> _R_REL)
reltime() {
  _diff=$(( $1 - NOW ))
  [ "$_diff" -lt 0 ] && _diff=0
  _d=$(( _diff / 86400 )); _h=$(( (_diff % 86400) / 3600 )); _m=$(( (_diff % 3600) / 60 ))
  if   [ "$_d" -gt 0 ]; then _R_REL="${_d}d${_h}h"
  elif [ "$_h" -gt 0 ]; then _R_REL="${_h}h${_m}m"
  else                       _R_REL="${_m}m"
  fi
}

# mini bar: $1=percent  $2=color  -> e.g. ███░░░░░ (ohne Fork -> _R_BAR)
bar() {
  _filled=$(( ($1 * 8 + 50) / 100 ))
  [ "$_filled" -gt 8 ] && _filled=8
  _empty=$(( 8 - _filled ))
  _out=""; _i=0
  while [ "$_i" -lt "$_filled" ]; do _out="${_out}${G_FILL}"; _i=$((_i+1)); done
  _rest=""; _i=0
  while [ "$_i" -lt "$_empty" ];  do _rest="${_rest}${G_EMPTY}"; _i=$((_i+1)); done
  _R_BAR="${2}${_out}${DIM}${_rest}${RST}"
}

sep="${DIM}  ${G_SEP}  ${RST}"

# --- context window ----------------------------------------------------------
ctx_str=""
if [ "$O_CTX" = 0 ]; then
  :
elif [ -n "$used" ]; then
  round_int "$used"; used_int=$_R_INT
  hue "$used_int" "$CTX_C"; c=$_R_HUE
  valc "$used_int" "$CTX_C"; tc=$_R_VALC
  bar "$used_int" "$c"
  ctx_str="${DIM}ctx${RST} ${_R_BAR} ${tc}${used_int}%${RST}"
else
  empty_bar=""; _i=0; while [ "$_i" -lt 8 ]; do empty_bar="${empty_bar}${G_EMPTY}"; _i=$((_i+1)); done
  ctx_str="${DIM}ctx ${empty_bar} --${RST}"
fi

# --- rate limits (Claude.ai subscription) ------------------------------------
five_pct_raw=$five_pct
limits_str=""
[ "$O_LIMITS" = 0 ] && five_pct="" && week_pct=""
if [ -n "$five_pct" ]; then
  round_int "$five_pct"; v=$_R_INT
  valc "$v" "$H5_C"; tc=$_R_VALC
  r=""
  if [ -n "$five_rst" ]; then reltime "$five_rst"; r=" ${DIM}${G_REL}${_R_REL}${RST}"; fi
  limits_str="${sep}${DIM}5h${RST} ${tc}${v}%${RST}${r}"
fi
if [ -n "$week_pct" ]; then
  round_int "$week_pct"; v=$_R_INT
  valc "$v" "$D7_C"; tc=$_R_VALC
  r=""
  if [ -n "$week_rst" ]; then reltime "$week_rst"; r=" ${DIM}${G_REL}${_R_REL}${RST}"; fi
  limits_str="${limits_str}  ${DIM}7d${RST} ${tc}${v}%${RST}${r}"
fi

# --- Fable-Wochenlimit (eigener Zähler, nicht Teil von seven_day) -------------
# Liest den 1-Zeilen-JSON-Cache ohne jq-Fork (Fallback auf jq bei unerwarteter Form).
fable_cache="$HOME/.claude/.fable-limit.json"
fable_pct=""
if [ "$O_FABLE" = 1 ]; then
  f_ts=0; f_raw=""
  if [ -s "$fable_cache" ]; then
    IFS= read -r f_raw < "$fable_cache" 2>/dev/null
    case "$f_raw" in
      *'"ts":'*)
        _tmp=${f_raw#*'"ts":'}
        f_ts=${_tmp%%[!0-9]*}
        case "$f_ts" in ''|*[!0-9]*) f_ts=0 ;; esac ;;
    esac
  fi
  if [ "$f_ts" -eq 0 ] || [ $(( NOW - f_ts )) -gt 300 ]; then
    # Dateimtime nur prüfen, wenn ts alt/leer (Drossel nach leerem touch)
    mtime_into "$fable_cache"; _fm=$_R_MT
    if [ $(( NOW - _fm )) -gt 300 ]; then
      touch "$fable_cache" 2>/dev/null
      (
        if [ -f "$HOME/.claude/.credentials.json" ]; then
          tok=$(jq -r '.claudeAiOauth.accessToken // empty' "$HOME/.claude/.credentials.json" 2>/dev/null)
        else
          tok=$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null \
                | jq -r '.claudeAiOauth.accessToken // empty')
        fi
        [ -n "$tok" ] && curl -s --max-time 3 'https://api.anthropic.com/api/oauth/usage' \
            -H "Authorization: Bearer $tok" -H 'anthropic-beta: oauth-2025-04-20' 2>/dev/null \
          | jq -c 'select(.limits != null)
                   | {ts: now|floor, lim: ([.limits[] | select(.kind=="weekly_scoped")][0])}' \
            > "${fable_cache}.tmp.$$" 2>/dev/null \
          && [ -s "${fable_cache}.tmp.$$" ] \
          && mv "${fable_cache}.tmp.$$" "$fable_cache" 2>/dev/null
      ) >/dev/null 2>&1 &
    fi
  fi
  if [ "$f_ts" -gt 0 ] && [ $(( NOW - f_ts )) -lt 1800 ]; then
    case "$f_raw" in
      *'"percent":'*)
        _tmp=${f_raw#*'"percent":'}
        fable_pct=${_tmp%%[!0-9.]*} ;;
      *'"lim":null'*) fable_pct="" ;;
      *) fable_pct=$(jq -r '.lim.percent // empty' "$fable_cache" 2>/dev/null) ;;
    esac
  fi
fi
if [ -n "$fable_pct" ]; then
  round_int "$fable_pct"; v=$_R_INT
  valc "$v" "$FAB_C"; tc=$_R_VALC
  limits_str="${limits_str}  ${DIM}F5${RST} ${tc}${v}%${RST}"
fi

# --- Limit-Log (Abo-Statistik) -----------------------------------------------
# Hängt max. 1x/min eine Zeile an ~/.claude/limit-log/<Monat>.tsv an.
if [ -n "$five_pct_raw" ]; then
  lim_log="$HOME/.claude/limit-log/${YM}.tsv"
  _lim_ts_file="$CACHE_ROOT/limit-log.ts"
  _lim_last=0
  if [ "$CACHE_OK" = 1 ] && [ -r "$_lim_ts_file" ]; then
    read -r _lim_last < "$_lim_ts_file" 2>/dev/null
    case "$_lim_last" in ''|*[!0-9]*) _lim_last=0 ;; esac
  else
    mtime_into "$lim_log"; _lim_last=$_R_MT
    if [ "$CACHE_OK" = 1 ] && [ "$_lim_last" -gt 0 ]; then
      printf '%s\n' "$_lim_last" > "${_lim_ts_file}.tmp.$$" 2>/dev/null \
        && mv "${_lim_ts_file}.tmp.$$" "$_lim_ts_file" 2>/dev/null
    fi
  fi
  if [ $(( NOW - _lim_last )) -ge 60 ]; then
    mkdir -p "${lim_log%/*}" 2>/dev/null
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$NOW" "$five_pct_raw" "$five_rst" "$week_pct" "$week_rst" "$fable_pct" \
      >> "$lim_log" 2>/dev/null
    [ "$CACHE_OK" = 1 ] && printf '%s\n' "$NOW" > "${_lim_ts_file}.tmp.$$" 2>/dev/null \
      && mv "${_lim_ts_file}.tmp.$$" "$_lim_ts_file" 2>/dev/null
  fi
fi

# --- session cost (Anthropic-Token diese Session, in EUR) --------------------
cost_str=""
logdir="$HOME/.claude/cost-log/${YM}"
if [ "$FREMD" = 0 ] && [ -n "$cost_raw" ] && [ -n "$session_id" ]; then
  _cf="$logdir/$session_id"
  _prev_cost=""
  [ -r "$_cf" ] && read -r _prev_cost < "$_cf" 2>/dev/null
  if [ "$_prev_cost" != "$cost_raw" ]; then
    [ -d "$logdir" ] || mkdir -p "$logdir" 2>/dev/null
    printf '%s\n' "$cost_raw" > "$_cf" 2>/dev/null
  fi
fi
if [ "$O_COST" = 1 ] && [ -n "$cost_raw" ]; then
  # USD->EUR Kurs: max. 1x/Tag holen, lokal cachen; offline -> Fallback
  rate_cache="$HOME/.claude/.usd_eur_rate"
  rate=""
  _rc_ts_file="$CACHE_ROOT/rate.ts"
  if [ -r "$rate_cache" ]; then
    _r_ts=0
    if [ "$CACHE_OK" = 1 ] && [ -r "$_rc_ts_file" ]; then
      read -r _r_ts < "$_rc_ts_file" 2>/dev/null
      case "$_r_ts" in ''|*[!0-9]*) _r_ts=0 ;; esac
    else
      mtime_into "$rate_cache"; _r_ts=$_R_MT
      if [ "$CACHE_OK" = 1 ] && [ "$_r_ts" -gt 0 ]; then
        printf '%s\n' "$_r_ts" > "${_rc_ts_file}.tmp.$$" 2>/dev/null \
          && mv "${_rc_ts_file}.tmp.$$" "$_rc_ts_file" 2>/dev/null
      fi
    fi
    [ $(( NOW - _r_ts )) -lt 86400 ] && read -r rate < "$rate_cache" 2>/dev/null
  fi
  if [ -z "$rate" ]; then
    rate=$(curl -s --max-time 1 'https://open.er-api.com/v6/latest/USD' 2>/dev/null | jq -r '.rates.EUR // empty')
    [ -z "$rate" ] && rate=0.86
    printf '%s\n' "$rate" > "$rate_cache" 2>/dev/null
    [ "$CACHE_OK" = 1 ] && printf '%s\n' "$NOW" > "${_rc_ts_file}.tmp.$$" 2>/dev/null \
      && mv "${_rc_ts_file}.tmp.$$" "$_rc_ts_file" 2>/dev/null
  fi

  # Monats-Summe: Summe der *anderen* Sessions 15 s cachen, eigenen cost_raw live addieren.
  # YYYY-MM im Schlüssel verhindert Falschwerte am Monatswechsel.
  other_usd=""
  if [ "$O_MONTH" = 1 ] && [ -n "$session_id" ]; then
    _mc_file="$CACHE_ROOT/month-${YM}-${session_id}.cache"
    if [ "$CACHE_OK" = 1 ] && [ -r "$_mc_file" ]; then
      { read -r _mc_ts; read -r _mc_val; } < "$_mc_file" 2>/dev/null
      case "$_mc_ts" in ''|*[!0-9]*) _mc_ts=0 ;; esac
      [ $(( NOW - _mc_ts )) -lt 15 ] && other_usd=$_mc_val
    fi
    if [ -z "$other_usd" ]; then
      # Summe aller anderen Dateien im Monatsordner (ein awk-Lauf)
      other_usd=$(awk -v skip="$logdir/$session_id" 'FILENAME != skip {s += $1} END {printf "%.6f", s + 0}' "$logdir"/* 2>/dev/null)
      [ -z "$other_usd" ] && other_usd=0
      if [ "$CACHE_OK" = 1 ]; then
        printf '%s\n%s\n' "$NOW" "$other_usd" > "${_mc_file}.tmp.$$" 2>/dev/null \
          && mv "${_mc_file}.tmp.$$" "$_mc_file" 2>/dev/null
      fi
    fi
    set -- $(awk -v c="$cost_raw" -v o="$other_usd" -v r="$rate" 'BEGIN {printf "%.2f %.2f", c * r, (c + o) * r}')
    cost_str="${sep}${COST_C}${1}${G_EUR}${RST} ${DIM}${G_SUM}${2}${G_EUR}${RST}"
  else
    cost_fmt=$(awk -v c="$cost_raw" -v r="$rate" 'BEGIN {printf "%.2f", c * r}')
    cost_str="${sep}${COST_C}${cost_fmt}${G_EUR}${RST}"
  fi
fi

# --- Session-Timer (Laufzeit dieser Claude-Code-Instanz) ---------------------
# Max. 2 Ziffern, Einheit skaliert mit: 0-59s -> 1.0-9.9m -> 10-59m -> 1.0-9.9h -> 10-99h.
time_str=""
if [ "$O_TIMER" = 1 ] && [ -n "$dur_ms" ]; then
  round_int "$dur_ms"
  secs=$(( _R_INT / 1000 ))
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

# --- git: lokaler Stand vs. letzter Push (upstream), 5 s gecacht -------------
git_str=""
if [ "$O_GIT" = 1 ] && [ -n "$cwd" ]; then
  _git_hit=0; _g_is=0; branch=''; _g_up=0; behind=0; ahead=0; files=0; ins=0; del=0; untracked=0
  _gc_file=""
  if [ "$CACHE_OK" = 1 ]; then
    set -- $(printf '%s' "$cwd" | cksum)
    _gc_file="$CACHE_ROOT/git-v2-${1}-${2}.cache"
    if [ -r "$_gc_file" ]; then
      {
        read -r _gc_ts
        read -r _g_is
        read -r branch
        read -r _g_up
        read -r behind
        read -r ahead
        read -r files
        read -r ins
        read -r del
        read -r untracked
      } < "$_gc_file" 2>/dev/null
      case "$_gc_ts" in ''|*[!0-9]*) _gc_ts=0 ;; esac
      [ $(( NOW - _gc_ts )) -lt 5 ] && _git_hit=1
    fi
  fi

  if [ "$_git_hit" = 0 ]; then
    _g_is=0; branch=''; _g_up=0; behind=0; ahead=0; files=0; ins=0; del=0; untracked=0
    if git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      _g_is=1
      branch=$(git -C "$cwd" branch --show-current 2>/dev/null)
      [ -z "$branch" ] && branch=$(git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
      if git -C "$cwd" rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
        _g_up=1
        # Remote-Refs frisch halten: Hintergrund-Fetch, gedrosselt (Default 15 min), nur bei Cache-Miss.
        gitdir=$(git -C "$cwd" rev-parse --absolute-git-dir 2>/dev/null)
        if [ -n "$gitdir" ]; then
          fetch_interval=$(git -C "$cwd" config --get statusline.fetch-interval 2>/dev/null)
          case "$fetch_interval" in ''|*[!0-9]*) fetch_interval=900 ;; esac
          fetch_marker="$gitdir/statusline-fetch"
          mtime_into "$fetch_marker"
          if [ $(( NOW - _R_MT )) -gt "$fetch_interval" ]; then
            touch "$fetch_marker" 2>/dev/null
            GIT_TERMINAL_PROMPT=0 git -C "$cwd" fetch --quiet >/dev/null 2>&1 &
          fi
        fi

        set -- $(git -C "$cwd" rev-list --left-right --count '@{u}...HEAD' 2>/dev/null)
        behind=${1:-0}
        ahead=${2:-0}
        shortstat=$(LC_ALL=C git -C "$cwd" diff --shortstat HEAD 2>/dev/null)
        # shortstat ohne grep-Forks parsen: " 2 files changed, 9 insertions(+), 5 deletions(-)"
        _prev=""
        for _tok in $shortstat; do
          case "$_tok" in
            file*)      files=$_prev ;;
            insertion*) ins=$_prev ;;
            deletion*)  del=$_prev ;;
          esac
          _prev=$_tok
        done
        set -- $(git -C "$cwd" ls-files --others --exclude-standard 2>/dev/null | wc -l)
        untracked=${1:-0}
      fi
    fi
    if [ -n "$_gc_file" ]; then
      printf '%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n%s\n' \
        "$NOW" "$_g_is" "$branch" "$_g_up" "$behind" "$ahead" "$files" "$ins" "$del" "$untracked" \
        > "${_gc_file}.tmp.$$" 2>/dev/null && mv "${_gc_file}.tmp.$$" "$_gc_file" 2>/dev/null
    fi
  fi

  if [ "$_g_is" = 1 ]; then
    git_str="${sep}${GIT_C}${G_BR} ${branch}${RST}"
    if [ "$_g_up" = 1 ]; then
      [ "$ahead" -gt 0 ] && git_str="${git_str} ${DIFF_C}${G_UP}${ahead}${RST}"
      [ "$behind" -gt 0 ] && git_str="${git_str} ${ALERT}${G_DOWN}${behind}${RST}"
      if [ "$files" -eq 0 ] && [ "$untracked" -eq 0 ]; then
        [ "$behind" -eq 0 ] && [ "$ahead" -eq 0 ] && git_str="${git_str} ${DIM}${G_OK} synced${RST}"
      else
        git_str="${git_str} ${DIFF_C}${G_D}${files}${RST} ${GIT_C}+${ins}${RST}${DIM}/${RST}${DEL_C}-${del}${RST}"
        [ "$untracked" -gt 0 ] && git_str="${git_str} ${DIM}+${untracked} neu${RST}"
      fi
    else
      git_str="${git_str} ${DIM}${G_NORE} remote${RST}"
    fi
  fi
fi

# --- Lokal-Modus (Claude Code gegen Ollama; claude-werkstatt/lokal) ----------
lokal_str=""
case "${ANTHROPIC_BASE_URL:-}" in *11434*)
  if [ "$O_LOKAL" = 1 ]; then
    if [ "$UNICODE" = 1 ]; then l_g='🦙'; else l_g='lokal'; fi
    l_model="${ANTHROPIC_MODEL:-?}"; l_model="${l_model#lokal-}"
    l_cpu=$(ps -Ao pcpu,comm 2>/dev/null | awk 'tolower($0) ~ /ollama/ {s+=$1} END{printf "%.0f", s+0}')
    l_ram=$(ollama ps 2>/dev/null | awk 'NR==2 {print $3" "$4}')
    l_tok=""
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
extra_str=""
if [ -n "${STATUSLINE_EXTRA:-}" ]; then
  extra_str=$(printf '%s' "$input" | sh -c "$STATUSLINE_EXTRA" 2>/dev/null | head -n 1)
  [ -n "$extra_str" ] && extra_str="${sep}${extra_str}"
fi

# --- Schnappschuss je Session (für andere Anzeigen, z. B. eine Handy-Seite) -----
# Modell, Effort, Kontext-% und Kosten dieser Session als kleine JSON-Datei; höchstens alle 10 s neu.
if [ -n "$session_id" ] && [ "$CACHE_OK" = 1 ]; then
  snap="$CACHE_ROOT/$session_id.json"
  _snap_ts_file="$CACHE_ROOT/.snap-${session_id}.ts"
  _snap_last=0
  [ -r "$_snap_ts_file" ] && read -r _snap_last < "$_snap_ts_file" 2>/dev/null
  case "$_snap_last" in ''|*[!0-9]*) _snap_last=0 ;; esac
  if [ $(( NOW - _snap_last )) -ge 10 ]; then
    printf '%s' "$input" | jq -c --argjson ts "$NOW" '{ts: $ts, model: (.model.display_name // null), effort: (.effort.level // null),
        ctx: (.context_window.used_percentage // null), cost_usd: (.cost.total_cost_usd // null)}' \
      > "${snap}.tmp.$$" 2>/dev/null && mv "${snap}.tmp.$$" "$snap" 2>/dev/null
    printf '%s\n' "$NOW" > "${_snap_ts_file}.tmp.$$" 2>/dev/null && mv "${_snap_ts_file}.tmp.$$" "$_snap_ts_file" 2>/dev/null
  fi
fi

# --- render ------------------------------------------------------------------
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
