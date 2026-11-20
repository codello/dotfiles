#!/usr/bin/env bash
# Export Zed Agent threads as condensed Markdown transcripts.
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: export-threads.sh [OPTIONS] [OUTPUT_DIR]

Writes one Markdown file per Zed Agent thread to OUTPUT_DIR and prints an
index (TSV: updated_at, thread id, folders, title, size in bytes, file) to stdout.
If OUTPUT_DIR is not given, a new temporary directory is used.

Options:
  --since DATE          Only threads updated on or after DATE (YYYY-MM-DD).
                        Default: 7 days ago.
  --until DATE          Only threads updated before DATE (YYYY-MM-DD).
  --project SUBSTRING   Only threads whose folder paths contain SUBSTRING.
  --include-subagents   Also export subagent threads.
  --db PATH             Path to threads.db.
                        Default: ~/Library/Application Support/Zed/threads/threads.db
  -h, --help            Show this help.
EOF
}

since=""
until_date=""
project=""
include_subagents=0
db="$HOME/Library/Application Support/Zed/threads/threads.db"
output_dir=""

while [ $# -gt 0 ]; do
	case "$1" in
	--since) since="$2"; shift 2 ;;
	--until) until_date="$2"; shift 2 ;;
	--project) project="$2"; shift 2 ;;
	--include-subagents) include_subagents=1; shift ;;
	--db) db="$2"; shift 2 ;;
	-h | --help) usage; exit 0 ;;
	-*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
	*) output_dir="$1"; shift ;;
	esac
done

for tool in sqlite3 zstd jq; do
	command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done
[ -f "$db" ] || { echo "Database not found: $db" >&2; exit 1; }

if [ -z "$since" ]; then
	since=$(date -u -v-7d +%Y-%m-%d 2>/dev/null || date -u -d '7 days ago' +%Y-%m-%d)
fi
if [ -z "$output_dir" ]; then
	output_dir=$(mktemp -d "${TMPDIR:-/tmp}/zed-threads.XXXXXX")
fi
mkdir -p "$output_dir"

work_dir=$(mktemp -d "${TMPDIR:-/tmp}/zed-threads-work.XXXXXX")
trap 'rm -rf "$work_dir"' EXIT

# Zed can write to the database while it runs. A copy gives a consistent snapshot.
sqlite3 "$db" ".backup '$work_dir/threads.db'"
snapshot="$work_dir/threads.db"

sql_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"; }

where="updated_at >= $(sql_quote "$since")"
[ -n "$until_date" ] && where="$where AND updated_at < $(sql_quote "$until_date")"
[ -n "$project" ] && where="$where AND instr(IFNULL(folder_paths, ''), $(sql_quote "$project")) > 0"
[ "$include_subagents" -eq 0 ] && where="$where AND parent_id IS NULL"

render_filter='
def trunc($n): if length > $n then .[0:$n] + " … [+\(length - $n) chars]" else . end;
def oneline: gsub("\\s*\\n\\s*"; " ⏎ ");
def mention:
  .uri as $uri
  | if ($uri | type) == "object" then
      ($uri | keys[0]) as $kind
      | ($uri[$kind]) as $value
      | "[@\($kind): \(if ($value | type) == "object"
          then ($value.abs_path // $value.url // $value.name // $value.title // $value.id // ($value | tojson))
          else ($value | tostring) end)]"
    else "[@\($uri | tostring)]" end;
def user_content:
  if has("Text") then .Text
  elif has("Mention") then (.Mention | mention)
  elif has("Image") then "[image]"
  else tojson | trunc(200) end;
def tool_result_text:
  (.content // []) | map(.Text // (tojson)) | join(" ") ;
def paths: map(if type == "object" then (.resolved // .requested // tojson) else tostring end) | join(", ");
def sandbox_request:
  [ (select(.unsandboxed == true) | "unsandboxed"),
    (select(.allow_fs_write_all == true) | "write: all"),
    (select((.fs_write_paths // []) | length > 0) | "write: \(.fs_write_paths | paths)"),
    (select(.allow_all_hosts == true) | "hosts: all"),
    (select((.allow_hosts // []) | length > 0) | "hosts: \(.allow_hosts | paths)"),
    (select(.reason) | "reason: \"\(.reason | oneline | trunc(300))\"") ]
  | if length > 0 then "\n  - Sandbox request: " + join("; ") else "" end;
def sandbox_grants:
  [ (select(.unsandboxed == true) | "unsandboxed"),
    (select(.sandbox_fallback == true) | "sandbox fallback"),
    (select(.allow_fs_write_all == true) | "write: all"),
    (select((.write_paths // []) | length > 0) | "write: \(.write_paths | paths)"),
    (select(.network_any_host == true) | "hosts: all"),
    (select((.network_hosts // []) | length > 0) | "hosts: \(.network_hosts | paths)") ]
  | join("; ");
def tool_input($use):
  ($use.input.value // $use.input // $use.raw_input) as $input
  | if ($use.name | test("terminal")) and ($input | type) == "object" then
      "`\($input.command // "" | oneline | trunc(400))` in `\($input.cd // "")`" + ($input | sandbox_request)
    else $input | tojson | trunc(300) end;
def tool_result($result):
  ($result | tool_result_text | oneline) as $text
  | if $text | startswith("Permission to run tool denied by user") then "**DENIED BY USER**"
    elif $text | startswith("Tool canceled by user") then "**CANCELED BY USER**"
    else "**ERROR:** \($text | trunc(600))" end;
def tool_use($results):
  .ToolUse as $use
  | ($results[$use.id]) as $result
  | "- tool `\($use.name)`: \(tool_input($use))"
    + (if $result != null and $result.is_error then "\n  - \(tool_result($result))" else "" end);
def agent_message:
  (.tool_results // {}) as $results
  | [.content[]
     | if has("Text") then (.Text | select(length > 0) | trunc(1200))
       elif has("ToolUse") then tool_use($results)
       else empty end]
  | select(length > 0)
  | "### Agent\n\n" + join("\n\n");
def message:
  if type == "string" then "### [\(.)]"
  elif has("User") then "### User\n\n" + ([.User.content[] | user_content] | join(""))
  elif has("Agent") then .Agent | agent_message
  elif has("Compaction") then
    "### [Compaction]\n\n" + (.Compaction.Summary // "[provider-native compaction]" | trunc(2000))
  else tojson | trunc(200) end;

"# \(.title)\n\n"
+ "- Thread: `\($id)`\n"
+ "- Updated: \(.updated_at)\n"
+ "- Folders: \($folders)\n"
+ (if .model then "- Model: \(.model.provider)/\(.model.model)\n" else "" end)
+ (if $parent != "" then "- Parent thread: `\($parent)`\n" else "" end)
+ ((.sandbox_grants // {}) | sandbox_grants | if . != "" then "- Sandbox grants for the thread (state at the end): \(.)\n" else "" end)
+ "\n" + ([.messages[] | message] | join("\n\n")) + "\n"
'

sep=$'\x1f'
sqlite3 -separator "$sep" "$snapshot" \
	"SELECT id, updated_at, data_type, replace(IFNULL(folder_paths, ''), char(10), ', '), IFNULL(parent_id, ''), replace(replace(summary, char(10), ' '), char(9), ' ')
	 FROM threads WHERE $where ORDER BY updated_at" |
	while IFS="$sep" read -r id updated_at data_type folders parent title; do
		raw="$work_dir/raw"
		sqlite3 "$snapshot" "SELECT writefile($(sql_quote "$raw"), data) FROM threads WHERE id = $(sql_quote "$id")" </dev/null >/dev/null
		case "$data_type" in
		zstd) zstd -qdc "$raw" >"$work_dir/thread.json" ;;
		*) cp "$raw" "$work_dir/thread.json" ;;
		esac

		# Threads without a user message contain no feedback.
		if ! jq -e 'any(.messages[]; type == "object" and has("User"))' "$work_dir/thread.json" >/dev/null; then
			continue
		fi

		file="$output_dir/${updated_at:0:10}-${id:0:8}.md"
		if jq -r --arg id "$id" --arg folders "${folders:-none}" --arg parent "$parent" \
			"$render_filter" "$work_dir/thread.json" >"$file"; then
			printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$updated_at" "$id" "$folders" "$title" "$(wc -c <"$file" | tr -d ' ')" "$file"
		else
			echo "Could not render thread $id" >&2
			rm -f "$file"
		fi
	done

echo "Output directory: $output_dir" >&2
