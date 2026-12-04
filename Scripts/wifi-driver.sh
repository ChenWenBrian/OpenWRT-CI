#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

CONFIG_FILE="/etc/modules.conf"
MODULES="ath11k ath11k_ahb ath11k_pci"
PROGRAM=${0##*/}

usage() {
	cat <<EOF
Usage: $PROGRAM <off|on|status|help>

  off, disable  Blacklist ath11k modules for the next boot.
  on, enable     Remove those blacklist entries.
  status         Show next-boot configuration and current module state.
  help           Show this help.

Changes do not unload or load drivers and do not reboot the router.
EOF
}

error() {
	printf '%s: %s\n' "$PROGRAM" "$*" >&2
	exit 1
}

if [ "$#" -gt 1 ]; then
	error "expected at most one argument"
fi

is_blacklisted() {
	module_name=$1
	[ -r "$CONFIG_FILE" ] || return 1

	awk -v module_name="$module_name" '
	{
		line = $0
		sub(/^[[:space:]]*/, "", line)
		if (line ~ /^#/ || line == "")
			next

		count = split(line, fields, /[[:space:]]+/)
		if (fields[1] == "blacklist" && fields[2] == module_name)
			found = 1
	}
	END {
		exit(found ? 0 : 1)
	}' "$CONFIG_FILE"
}

set_off() {
	[ -e "$CONFIG_FILE" ] || : > "$CONFIG_FILE" || error "cannot create $CONFIG_FILE"
	[ -r "$CONFIG_FILE" ] || error "cannot read $CONFIG_FILE"
	[ -w "$CONFIG_FILE" ] || error "cannot write $CONFIG_FILE (run as root)"

	missing=""
	for module in $MODULES; do
		if ! is_blacklisted "$module"; then
			missing="$missing $module"
		fi
	done

	if [ -n "$missing" ]; then
		marker_found=no
		if grep -Fqx '# Managed by wifi-driver' "$CONFIG_FILE"; then
			marker_found=yes
		fi

		if ! {
			if [ "$marker_found" = no ]; then
				printf '\n# Managed by wifi-driver\n'
			fi
			for module in $missing; do
				printf 'blacklist %s\n' "$module"
			done
		} >> "$CONFIG_FILE"; then
			error "failed to update $CONFIG_FILE"
		fi
	fi

	printf 'ath11k modules are blacklisted for the next boot; no reboot or live unload was performed.\n'
}

set_on() {
	[ -e "$CONFIG_FILE" ] || {
		printf 'No %s found; no blacklist entries to remove.\n' "$CONFIG_FILE"
		return 0
	}
	[ -r "$CONFIG_FILE" ] || error "cannot read $CONFIG_FILE"
	[ -w "$CONFIG_FILE" ] || error "cannot write $CONFIG_FILE (run as root)"

	tmp_file="${CONFIG_FILE}.tmp.$$"
	trap 'rm -f "$tmp_file"' 0
	trap 'exit 1' HUP INT TERM

	if ! cp -p "$CONFIG_FILE" "$tmp_file"; then
		error "cannot create temporary file $tmp_file"
	fi
	if ! awk -v modules="$MODULES" '
	BEGIN {
		count = split(modules, names, " ")
		for (i = 1; i <= count; i++)
			target[names[i]] = 1
	}
	{
		original = $0
		line = $0
		sub(/^[[:space:]]*/, "", line)
		if (line == "# Managed by wifi-driver")
			next

		if (line !~ /^#/) {
			count = split(line, fields, /[[:space:]]+/)
			if (fields[1] == "blacklist" && (fields[2] in target))
				next
		}
		print original
	}' "$CONFIG_FILE" > "$tmp_file"; then
		error "failed to process $CONFIG_FILE"
	fi
	if ! mv -f "$tmp_file" "$CONFIG_FILE"; then
		error "failed to replace $CONFIG_FILE"
	fi

	trap - 0 HUP INT TERM
	printf 'ath11k blacklist entries removed; changes apply on the next boot. No driver was loaded and no reboot was performed.\n'
}

show_status() {
	blacklisted=0
	printf 'Next-boot configuration (%s):\n' "$CONFIG_FILE"
	for module in $MODULES; do
		if is_blacklisted "$module"; then
			printf '  %-12s blacklisted\n' "$module"
			blacklisted=$((blacklisted + 1))
		else
			printf '  %-12s allowed\n' "$module"
		fi
	done

	case "$blacklisted" in
		0) printf '  Result: WiFi driver modules are allowed to load on next boot.\n' ;;
		3) printf '  Result: ath11k WiFi driver modules are blocked on next boot.\n' ;;
		*) printf '  Result: partial blacklist; inspect %s.\n' "$CONFIG_FILE" ;;
	esac

	loaded=""
	for module in $MODULES; do
		if [ -d "/sys/module/$module" ]; then
			loaded="$loaded $module"
		fi
	done
	if [ -n "$loaded" ]; then
		printf 'Currently present in the kernel:%s\n' "$loaded"
	else
		printf 'Currently present in the kernel: none of these modules\n'
	fi
	printf 'Note: changing the blacklist does not change the currently running kernel.\n'
}

case "${1-}" in
	off|disable) set_off ;;
	on|enable) set_on ;;
	status) show_status ;;
	""|help|-h|--help) usage ;;
	*)
		printf '%s: unknown command: %s\n' "$PROGRAM" "$1" >&2
		usage >&2
		exit 2
		;;
esac
