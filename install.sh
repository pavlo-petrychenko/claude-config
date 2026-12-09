#!/usr/bin/env bash
# claude-config installer: merges agents, skills, CLAUDE.md, settings and (optionally) MCP servers
# into an existing ~/.claude. Never overwrites a file you changed without asking.
#
#   curl -fsSL https://raw.githubusercontent.com/pavlo-petrychenko/claude-config/main/install.sh | bash
#   ./install.sh [--dry-run] [--yes] [--ref <tag|branch>] [--mcp] [--uninstall] [--help]
set -euo pipefail

REPO_NAME="claude-config"
REPO_URL="${CLAUDE_CONFIG_REPO_URL:-https://github.com/pavlo-petrychenko/claude-config.git}"
STATE_DIR="${CLAUDE_CONFIG_REPO_DIR:-$HOME/.local/share/claude-config}"
MARK="# claude-config"          # suffix that marks hook commands owned by this repo
TS="$(date +%Y%m%d-%H%M%S)"

DRY=0; YES=0; UNINSTALL=0; WITH_MCP=0; REF=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --yes|-y) YES=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --mcp) WITH_MCP=1 ;;
    --ref) REF="${2:?--ref needs a value}"; shift ;;
    --ref=*) REF="${1#--ref=}" ;;
    -h|--help)
      sed -n '2,6p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//' || true
      echo "  --dry-run   print every change, write nothing"
      echo "  --yes       no questions; a file of yours that differs is kept"
      echo "  --ref REF   tag or branch to install (default: newest v* tag, else main)"
      echo "  --mcp       also add the optional MCP servers whose programs exist here"
      echo "  --uninstall remove what this installer added"
      exit 0 ;;
    *) echo "✗ unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ -t 1 ]; then G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; D=$'\033[2m'; N=$'\033[0m'; else G=; Y=; R=; D=; N=; fi
ok()   { echo "${G}✓${N} $*"; }
warn() { echo "${Y}!${N} $*"; }
die()  { echo "${R}✗${N} $*" >&2; exit 1; }
say()  { echo "${D}  $*${N}"; }

command -v git >/dev/null || die "git is required"
command -v jq  >/dev/null || die "jq is required (brew install jq / apt install jq)"

# ---------- bootstrap: run from a pipe, so there is no repo around us ----------
SELF="${BASH_SOURCE[0]:-}"
ROOT=""
if [ -n "$SELF" ] && [ -f "$SELF" ]; then ROOT="$(cd "$(dirname "$SELF")" && pwd)"; fi
if [ -z "$ROOT" ] || [ ! -d "$ROOT/claude" ]; then
  if [ -z "$REF" ]; then
    REF="$(git ls-remote --tags --refs "$REPO_URL" 'v*' 2>/dev/null | sed 's#.*refs/tags/##' | sort -V | tail -n1 || true)"
    [ -n "$REF" ] || REF="main"
  fi
  if [ "$DRY" = 1 ]; then CLONE="$(mktemp -d)/$REPO_NAME"; else CLONE="$STATE_DIR"; fi
  if [ -d "$CLONE/.git" ]; then
    git -C "$CLONE" fetch -q --tags origin || die "cannot update $CLONE"
  else
    mkdir -p "$(dirname "$CLONE")"
    git clone -q "$REPO_URL" "$CLONE" || die "cannot clone $REPO_URL"
  fi
  git -C "$CLONE" checkout -q "$REF" || die "ref not found: $REF"
  if git -C "$CLONE" symbolic-ref -q HEAD >/dev/null; then git -C "$CLONE" merge -q --ff-only "origin/$REF" 2>/dev/null || true; fi
  ok "fetched $REPO_NAME at $REF"
  args=(); [ "$DRY" = 1 ] && args+=(--dry-run); [ "$YES" = 1 ] && args+=(--yes)
  [ "$UNINSTALL" = 1 ] && args+=(--uninstall); [ "$WITH_MCP" = 1 ] && args+=(--mcp)
  exec bash "$CLONE/install.sh" "${args[@]}" --ref "$REF"
fi

CLAUDE_HOME="$HOME/.claude"
SETTINGS="$CLAUDE_HOME/settings.json"
CLAUDE_JSON="$HOME/.claude.json"
INSTALLED="$STATE_DIR/.installed"

sha() { if command -v shasum >/dev/null; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
backup() { # backup <file>  (copy to <file>.bak-claude-config-<ts>)
  [ -e "$1" ] || return 0
  [ "$DRY" = 1 ] || cp -p "$1" "$1.bak-$REPO_NAME-$TS"
  say "backup: ${1/#$HOME/~}.bak-$REPO_NAME-$TS"
}
have_tty() { { : </dev/tty; } 2>/dev/null; }
ask() { # ask <question> <default y|n>  -> 0 for yes
  local def="$2" a=""
  if [ "$YES" = 1 ] || ! have_tty; then [ "$def" = y ]; return; fi
  read -r -p "$1 [$( [ "$def" = y ] && echo Y/n || echo y/N )] " a </dev/tty || a=""
  a="${a:-$def}"; [[ "$a" =~ ^[Yy] ]]
}
render() { local t; t="$(cat "$1")"; printf '%s' "${t//__HOME__/$HOME}"; }
short() { echo "${1/#$HOME/~}"; }

[ -n "$REF" ] || REF="$(git -C "$ROOT" describe --tags --always 2>/dev/null || echo unknown)"
COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"

FILES_TSV="$(mktemp)"; trap 'rm -f "$FILES_TSV"' EXIT   # dest<TAB>sha of what we installed
PREV_FILES="{}"; PREV='{}'
if [ -f "$INSTALLED" ]; then PREV="$(cat "$INSTALLED")"; PREV_FILES="$(jq -c '.files // {}' <<<"$PREV")"; fi
prev_sha() { jq -r --arg k "$1" '.[$k] // empty' <<<"$PREV_FILES"; }

# ---------- uninstall ----------
if [ "$UNINSTALL" = 1 ]; then
  [ -f "$INSTALLED" ] || die "nothing to uninstall: $(short "$INSTALLED") not found"
  echo "claude-config uninstall$( [ "$DRY" = 1 ] && echo ' (dry run)')"
  removed=0; kept=0
  while IFS=$'\t' read -r dest want; do
    [ -n "$dest" ] || continue
    if [ ! -e "$dest" ]; then continue; fi
    if [ "$(sha "$dest")" = "$want" ]; then
      [ "$DRY" = 1 ] || rm -f "$dest"
      ok "removed $(short "$dest")"; removed=$((removed+1))
    else
      warn "kept $(short "$dest") (you changed it)"; kept=$((kept+1))
    fi
  done < <(jq -r '.files // {} | to_entries[] | [.key,.value] | @tsv' <<<"$PREV")
  # prune empty dirs we may have left
  if [ "$DRY" != 1 ]; then
    jq -r '.files // {} | keys[]' <<<"$PREV" | while read -r f; do d="$(dirname "$f")"
      while [ "$d" != "$CLAUDE_HOME" ] && [ "$d" != "$HOME/.agents" ] && [ "$d" != "$HOME" ] && rmdir "$d" 2>/dev/null; do d="$(dirname "$d")"; done; done
  fi
  if [ -f "$SETTINGS" ]; then
    backup "$SETTINGS"
    new="$(jq --argjson added "$(jq -c '.settings_added // {}' <<<"$PREV")" --arg mark "$MARK" '
      def clean_hooks:
        if .hooks then
          .hooks |= (with_entries(.value |= (map(.hooks |= map(select((.command // "") | endswith($mark) | not))) | map(select((.hooks|length)>0))))
                     | with_entries(select((.value|length)>0)))
          | if (.hooks|length)==0 then del(.hooks) else . end
        else . end;
      def getp($p): try getpath($p) catch null;
      reduce ($added | [paths(type!="object")][]) as $p (.;
        if getp($p) == ($added|getpath($p)) then delpaths([$p]) else . end)
      | (reduce ([paths(type=="object" and length==0)] | sort | reverse)[] as $p (.; delpaths([$p])))
      | clean_hooks' "$SETTINGS")"
    [ "$DRY" = 1 ] || printf '%s\n' "$new" > "$SETTINGS"
    ok "removed our hooks and settings from $(short "$SETTINGS")"
  fi
  mcps="$(jq -r '.mcp_added // [] | .[]' <<<"$PREV")"
  if [ -n "$mcps" ]; then
    backup "$CLAUDE_JSON"
    for n in $mcps; do
      if [ "$DRY" != 1 ]; then
        if [ -f "$CLAUDE_JSON" ]; then t="$(jq --arg n "$n" 'del(.mcpServers[$n])' "$CLAUDE_JSON")"; printf '%s\n' "$t" > "$CLAUDE_JSON"; fi
      fi
      ok "removed MCP server $n"
    done
  fi
  [ "$DRY" = 1 ] || rm -f "$INSTALLED"
  echo; ok "uninstalled ($removed files removed, $kept kept). Backups are *.bak-$REPO_NAME-* next to the originals."
  exit 0
fi

# ---------- install ----------
echo "claude-config $REF$( [ "$DRY" = 1 ] && echo ' (dry run: nothing is written)')"
n_new=0; n_upd=0; n_same=0; n_keep=0

place() { # place <src> <dest>
  local src="$1" dest="$2" want have prev
  want="$(sha "$src")"
  if [ ! -e "$dest" ]; then
    [ "$DRY" = 1 ] || { mkdir -p "$(dirname "$dest")"; cp -p "$src" "$dest"; }
    say "new      $(short "$dest")"; n_new=$((n_new+1)); printf '%s\t%s\n' "$dest" "$want" >> "$FILES_TSV"; return
  fi
  have="$(sha "$dest")"; prev="$(prev_sha "$dest")"
  if [ "$have" = "$want" ]; then
    n_same=$((n_same+1)); printf '%s\t%s\n' "$dest" "$want" >> "$FILES_TSV"; return
  fi
  if [ -n "$prev" ] && [ "$have" = "$prev" ]; then      # still our old copy: update in place
    [ "$DRY" = 1 ] || cp -p "$src" "$dest"
    say "update   $(short "$dest")"; n_upd=$((n_upd+1)); printf '%s\t%s\n' "$dest" "$want" >> "$FILES_TSV"; return
  fi
  if ask "! $(short "$dest") exists and differs. Overwrite it (a backup is kept)?" n; then
    backup "$dest"; [ "$DRY" = 1 ] || cp -p "$src" "$dest"
    say "replace  $(short "$dest")"; n_upd=$((n_upd+1)); printf '%s\t%s\n' "$dest" "$want" >> "$FILES_TSV"
  else
    warn "kept your $(short "$dest") (differs from ours)"; n_keep=$((n_keep+1))
    [ -n "$prev" ] && printf '%s\t%s\n' "$dest" "$prev" >> "$FILES_TSV" || true
  fi
}

# 1. files: CLAUDE.md, agents, skills, ~/.agents skills
place "$ROOT/claude/CLAUDE.md" "$CLAUDE_HOME/CLAUDE.md"
while IFS= read -r -d '' f; do place "$f" "$CLAUDE_HOME/${f#"$ROOT/claude/"}"; done \
  < <(find "$ROOT/claude/agents" "$ROOT/claude/skills" -type f ! -name .DS_Store -print0 | sort -z)
while IFS= read -r -d '' f; do place "$f" "$HOME/.agents/skills/${f#"$ROOT/agents-skills/"}"; done \
  < <(find "$ROOT/agents-skills" -type f ! -name .DS_Store -print0 | sort -z)
ok "files: $n_new new, $n_upd updated, $n_same unchanged, $n_keep of yours kept"

# 2. settings.json: add keys you do not have; never change one you have
mkdir -p "$CLAUDE_HOME" 2>/dev/null || true
EXISTING='{}'
if [ -f "$SETTINGS" ]; then EXISTING="$(cat "$SETTINGS")"; jq -e . >/dev/null <<<"$EXISTING" || die "$(short "$SETTINGS") is not valid JSON; fix it first"; fi
BASE="$(render "$ROOT/claude/settings.json")"
DELTA="$(jq -n --argjson ex "$EXISTING" --argjson b "$BASE" '
  def getp($p): try ($ex|getpath($p)) catch null;
  reduce ($b | [paths(type!="object")][]) as $p ({};
    if getp($p) == null then setpath($p; $b|getpath($p)) else . end)')"
# hooks: only those whose program exists here
n_hooks=0; n_hooks_skip=0
HOOKS="$(render "$ROOT/claude/hooks.optional.json")"
sel='[]'
while IFS=$'\t' read -r idx req; do
  present=0
  if [[ "$req" == */* ]]; then [ -x "$req" ] && present=1; else command -v "$req" >/dev/null && present=1; fi
  if [ "$present" = 1 ]; then sel="$(jq -c --argjson i "$idx" --argjson h "$HOOKS" '. + [$h[$i]]' <<<"$sel")"; n_hooks=$((n_hooks+1)); else n_hooks_skip=$((n_hooks_skip+1)); fi
done < <(jq -r 'to_entries[] | [.key, .value.requires] | @tsv' <<<"$HOOKS")
NEW="$(jq --argjson d "$DELTA" --argjson sel "$sel" --arg mark "$MARK" '
  . * $d
  | (if .hooks then .hooks |= (with_entries(.value |= (map(.hooks |= map(select((.command // "") | endswith($mark) | not))) | map(select((.hooks|length)>0))))
        | with_entries(select((.value|length)>0))) else . end)
  | reduce $sel[] as $h (.; .hooks[$h.event] = ((.hooks[$h.event] // []) + [{hooks: [({type:"command", command: ($h.command + " " + $mark)} + (if $h.timeout then {timeout:$h.timeout} else {} end))]}]))
  | if (.hooks // {}) == {} then del(.hooks) else . end' <<<"$EXISTING")"
if [ "$NEW" != "$(jq . <<<"$EXISTING")" ]; then
  [ -f "$SETTINGS" ] && backup "$SETTINGS"
  if [ "$DRY" != 1 ]; then printf '%s\n' "$NEW" > "$SETTINGS"; fi
  ok "settings.json merged: $(jq '[paths(type!="object")]|length' <<<"$DELTA") key(s) added, $n_hooks optional hook(s) set, your other hooks untouched"
else
  ok "settings.json already up to date"
fi
[ "$n_hooks_skip" -gt 0 ] && warn "$n_hooks_skip optional hook(s) skipped: their program is not installed here"

# 3. MCP servers: opt-in
MCP_ADDED='[]'
TPL="$ROOT/mcp/mcp-servers.template.json"
if [ "$WITH_MCP" = 0 ] && ask "Add the optional MCP servers whose programs exist here?" n; then WITH_MCP=1; fi
if [ "$WITH_MCP" = 1 ]; then
  TXT="$(render "$TPL")"
  CUR='{}'; [ -f "$CLAUDE_JSON" ] && CUR="$(jq -c '.mcpServers // {}' "$CLAUDE_JSON")"
  while IFS=$'\t' read -r name req; do
    present=0
    if [[ "$req" == */* ]]; then [ -e "$req" ] && present=1; else command -v "$req" >/dev/null && present=1; fi
    if [ "$present" = 0 ]; then warn "MCP $name skipped: $req not found"; continue; fi
    if jq -e --arg n "$name" 'has($n)' <<<"$CUR" >/dev/null; then
      if jq -e --arg n "$name" '.mcp_added // [] | index($n)' <<<"$PREV" >/dev/null; then ok "MCP $name already added"; MCP_ADDED="$(jq -c --arg n "$name" '. + [$n]' <<<"$MCP_ADDED")"
      else warn "MCP $name already configured; kept yours"; fi
      continue
    fi
    spec="$(jq -c --arg n "$name" '.[$n] | del(._requires)' <<<"$TXT")"
    [ -f "$CLAUDE_JSON" ] && backup "$CLAUDE_JSON"
    if [ "$DRY" != 1 ]; then
      if command -v claude >/dev/null && [ -z "${CLAUDE_CONFIG_NO_CLI:-}" ]; then claude mcp add-json -s user "$name" "$spec" >/dev/null
      else
        [ -f "$CLAUDE_JSON" ] || echo '{}' > "$CLAUDE_JSON"
        t="$(jq --arg n "$name" --argjson s "$spec" '.mcpServers[$n] = $s' "$CLAUDE_JSON")"; printf '%s\n' "$t" > "$CLAUDE_JSON"
      fi
    fi
    ok "MCP $name added (secrets stay as \${VAR}; export them in your shell)"
    MCP_ADDED="$(jq -c --arg n "$name" '. + [$n]' <<<"$MCP_ADDED")"
  done < <(jq -r 'to_entries[] | [.key, .value._requires] | @tsv' <<<"$TXT")
else
  say "MCP servers skipped (add them with --mcp)"
fi
# keep servers added by an earlier run
MCP_ADDED="$(jq -c -n --argjson a "$MCP_ADDED" --argjson p "$(jq -c '.mcp_added // []' <<<"$PREV")" '($p + $a) | unique')"

# 4. .installed
if [ "$DRY" != 1 ]; then
  mkdir -p "$STATE_DIR"
  files_json="$(jq -R -s -c 'split("\n") | map(select(length>0) | split("\t") | {key:.[0], value:.[1]}) | from_entries' "$FILES_TSV")"
  settings_added="$(jq -c -n --argjson p "$(jq -c '.settings_added // {}' <<<"$PREV")" --argjson d "$DELTA" '$p * $d')"
  jq -n --arg ref "$REF" --arg commit "$COMMIT" --argjson files "$files_json" --argjson sa "$settings_added" --argjson mcp "$MCP_ADDED" \
    '{ref:$ref, commit:$commit, files:$files, settings_added:$sa, mcp_added:$mcp}' > "$INSTALLED"
fi
echo
ok "done$( [ "$DRY" = 1 ] && echo ' (dry run, nothing written)'): claude-config $(git -C "$ROOT" describe --tags --always 2>/dev/null || echo "$REF")"
