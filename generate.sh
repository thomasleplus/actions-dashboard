#!/usr/bin/env bash
set -euo pipefail

inputs=()
output=
output_file=out.md
# Flag active workflows whose last run on main is older than this.
stale_days=35

usage() {
	cat <<EOF
usage: ${0##*/} [-h] -o OUTFILE [-i FILE]...

    -h  display this help
    -i  input file path
    -o  output markdown file path
EOF
	exit 1
}

urlencode() {
	for ((i = 0; i < "${#1}"; i++)); do
		local c="${1:i:1}"
		case $c in
		[a-zA-Z0-9.~_-]) printf '%s' "$c" ;;
		*) printf '%%%02X' "'$c" ;;
		esac
	done
}

isurl() { [[ "$1" =~ ^https?:// ]]; }

writeout() { output="$output""$1"; }

parse_repo() {
	project="$1"
	repo="https://github.com/${project}"
	writeout "| [${project}]($repo) |"

	# Fetch the workflows in a plain assignment so that "set -e" aborts the
	# script if the API call fails (e.g. rate limiting): a failure inside
	# < <(command) would go unnoticed and silently drop the badges.
	auth=()
	if [ -n "${GITHUB_TOKEN:-}" ]; then
		auth=(--header "authorization: Bearer ${GITHUB_TOKEN}")
	fi
	workflows="$(curl -fsSL "${auth[@]+"${auth[@]}"}" "https://api.github.com/repos/${1}/actions/workflows" | jq -r '.workflows[] | [.id, .name, .path, .state] | @tsv')"

	# Badges of workflows whose results may be outdated go in their own
	# columns instead of the Actions column.
	stale=
	disabled=

	# Read the loop with <<< so writeout updates "output" in this shell; piping
	# into "while" would run the loop in a subshell and lose the badges.
	while IFS=$'\t' read -r id name path state; do
		[ -z "$name" ] && continue
		# Skip workflows that never ran on main (e.g. PR-only or release
		# workflows): their badge would always say "no status".
		last_run_days="$(curl -fsSL "${auth[@]+"${auth[@]}"}" "https://api.github.com/repos/${1}/actions/workflows/${id}/runs?branch=main&per_page=1" | jq -r '.workflow_runs[0].created_at // empty | (now - fromdateiso8601) / 86400 | floor')"
		[ -z "$last_run_days" ] && continue
		encoded_name="$(urlencode "${name}")"
		# Badges must be addressed by workflow file rather than by name: the
		# legacy name-based badge URL reports "no status" when filtered on a
		# branch. Dynamic workflows (e.g. Dependabot Updates) keep their full
		# "dynamic/..." path.
		workflow="${path#.github/workflows/}"
		# Flag results that may be outdated: disabled workflows (e.g. scheduled
		# workflows that GitHub disables after 60 days of repository inactivity)
		# and active workflows that haven't run on main recently. The badge
		# gets a tooltip with the reason.
		column=actions
		title=
		if [ "$state" != "active" ]; then
			column=disabled
			title=" \"Workflow disabled (${state})\""
		elif [ "$last_run_days" -gt "$stale_days" ]; then
			column=stale
			title=" \"Last run on main ${last_run_days} days ago\""
		fi
		# Filter on the main branch so that runs on other branches (e.g.
		# dependabot PRs) don't affect the badge status.
		badge=" [![${name}](${repo}/actions/workflows/${workflow}/badge.svg?branch=main${title})](${repo}/actions?query=workflow:\"${encoded_name}\"+branch:main)"
		case $column in
		stale) stale="${stale}${badge}" ;;
		disabled) disabled="${disabled}${badge}" ;;
		*) writeout "$badge" ;;
		esac
	done <<<"$workflows"

	writeout " [![GitHub Issues](https://img.shields.io/github/issues/${1}.svg)](https://github.com/${1}/issues)"
	writeout " [![GitHub PR](https://img.shields.io/github/issues-pr/${1}.svg)](https://github.com/${1}/pulls)"
	writeout " [![OpenSSF Scorecard](https://api.securityscorecards.dev/projects/github.com/${1}/badge)](https://securityscorecards.dev/viewer/?uri=github.com/${1})"

	writeout " |${stale} |${disabled} |\n"
	echo " Generated markdown for $1"
}

[ "$#" -lt 4 ] && usage
command -v jq >/dev/null || {
	echo "Need jq"
	exit 1
}

OPTIND=1
while getopts ":ho:i:" opt; do
	case $opt in
	i)
		inputs+=("$OPTARG")
		;;
	o)
		output_file="$OPTARG"
		;;
	*)
		usage
		;;
	esac
done

[[ "$output_file" != *.md ]] && output_file="$output_file".md

# GitHub shrinks the badges in a table to fit narrow screens, down to the width
# of the longest word in their column's header. Make the headers non-breaking
# so that the badge columns stay about as wide as a badge and the table scrolls
# sideways instead. Use sed rather than ${1// /&nbsp;}: bash 5.2 replaces the
# "&" with the matched space (patsub_replacement), and quoting it doesn't work
# in bash 3.2 (macOS).
# shellcheck disable=SC2001
nowrap() { sed 's/ /\&nbsp;/g' <<<"$1"; }

writeout "| Repo | $(nowrap "Actions run on main in the last ${stale_days} days") | $(nowrap "💤 Workflows over ${stale_days} days") | $(nowrap "⚠️ Disabled workflows") |\n"
writeout "| --- | --- | --- | --- |\n"
for i in "${inputs[@]+"${inputs[@]}"}"; do
	echo Generating markdown for "${i##*/}"...
	count=0
	# Using while read < <(command) syntax is needed otherwise updated
	# count gets lost in subshell
	while read -r line; do
		[[ "$line" = \#* ]] && continue
		[ -z "$line" ] && continue
		parse_repo "$line"
		count=$((count + 1))
	done < <(if isurl "$i"; then curl -fsSL "$i"; else cat "$i"; fi)
	[ $count -eq 0 ] && {
		echo "Failed to read $i"
		exit 1
	}
	writeout "---\n\n"
done

echo -e "$output" >"$output_file"
echo Wrote to "$output_file"
