#!/usr/bin/env bash
set -euo pipefail

inputs=()
output=
output_file=out.md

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

	# Read the loop with < <(command) so writeout updates "output" in this
	# shell; piping into "while" would run the loop in a subshell and lose the
	# badges.
	while read -r name; do
		encoded_name="$(urlencode "${name}")"
		writeout " ["
		# Filter on the main branch so that runs on other branches (e.g.
		# dependabot PRs) don't affect the badge status.
		writeout "![${name}](${repo}/workflows/${encoded_name}/badge.svg?branch=main)"
		writeout "]"
		writeout "(${repo}/actions?query=workflow:\"${encoded_name}\"+branch:main)"
	done < <(curl -fsSL "https://api.github.com/repos/${1}/actions/workflows" | jq -r '.workflows[].name')

	writeout " [![GitHub PR](https://img.shields.io/github/issues/${1}.svg)](https://gitHub.com/${1}/issues)"
	writeout " [![GitHub PR](https://img.shields.io/github/issues-pr/${1}.svg)](https://gitHub.com/${1}/pulls)"
	writeout " [![OpenSSF Scorecard](https://api.securityscorecards.dev/projects/github.com/${1}/badge)](https://securityscorecards.dev/viewer/?uri=github.com/${1})"

	writeout " |\n"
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

writeout "| Repo | Actions |\n"
writeout "| --- | --- |\n"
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
