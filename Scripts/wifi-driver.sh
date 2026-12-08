#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

CONFIG_FILE="/etc/modules.conf"
MODULES="ath11k ath11k_ahb ath11k_pci"
MARKER="# Managed by wifi-driver"
PROGRAM=${0##*/}

usage() {
	cat <<EOF
Usage: $PROGRAM <off|on|status|help>

  off, disable  Blacklist ath11k modules for the next boot.
  on, enable    Remove those blacklist entries.
  status        Show next-boot configuration and current module state.
  help          Show this help.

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

has_ath11k_modules() {
	kver=$(uname -r 2>/dev/null)
	[ -n "$kver" ] || return 1
	for f in "/lib/modules/$kver"/ath11k*.ko*; do
		[ -e "$f" ] && return 0
	done
	return 1
}

is_blacklisted() {
	module_name=$1
	[ -r "$CONFIG_FILE" ] || return 1

	awk -v module_name="$module_name" '
	{
		line = $0
		sub(/^[[:space:]]*/, "", line)
		if (line ~ /^#/ || line == "")
			next

		split(line, fields, /[[:space:]]+/)
		if (fields[1] == "blacklist" && fields[2] == module_name)
			found = 1
	}
	END {
		exit(found ? 0 : 1)
	}' "$CONFIG_FILE"
}

rewrite_config() {
	mode=$1

	if [ -e "$CONFIG_FILE" ]; then
		[ -r "$CONFIG_FILE" ] || error "cannot read $CONFIG_FILE"
		[ -w "$CONFIG_FILE" ] || error "cannot write $CONFIG_FILE (run as root)"
	else
		parent_dir=${CONFIG_FILE%/*}
		[ -w "$parent_dir" ] || error "cannot create $CONFIG_FILE (run as root)"
	fi

	tmp_file="${CONFIG_FILE}.tmp.$$"
	trap 'rm -f "$tmp_file"' 0
	trap 'exit 1' HUP INT TERM

	if [ -e "$CONFIG_FILE" ]; then
		if ! cp -p "$CONFIG_FILE" "$tmp_file"; then
			error "cannot create temporary file $tmp_file"
		fi
		src_file="$CONFIG_FILE"
	else
		if ! : > "$tmp_file" || ! chmod 0644 "$tmp_file"; then
			error "cannot create temporary file $tmp_file"
		fi
		src_file="/dev/null"
	fi

	if ! awk -v modules="$MODULES" -v marker="$MARKER" -v mode="$mode" '
	BEGIN {
		count = split(modules, names, " ")
		for (i = 1; i <= count; i++)
			target[names[i]] = 1
		n = 0
	}
	{
		original = $0
		line = $0
		sub(/^[[:space:]]*/, "", line)
		if (line == marker) {
			if (n > 0 && out[n] ~ /^[[:space:]]*$/)
				n--
			next
		}
		if (line !~ /^#/) {
			split(line, fields, /[[:space:]]+/)
			if (fields[1] == "blacklist" && (fields[2] in target))
				next
		}
		out[++n] = original
	}
	END {
		for (i = 1; i <= n; i++)
			print out[i]
		if (mode == "off") {
			if (n > 0 && out[n] !~ /^[[:space:]]*$/)
				print ""
			print marker
			for (i = 1; i <= count; i++)
				print "blacklist " names[i]
		}
	}' "$src_file" > "$tmp_file"; then
		error "failed to process $CONFIG_FILE"
	fi

	if ! mv -f "$tmp_file" "$CONFIG_FILE"; then
		error "failed to replace $CONFIG_FILE"
	fi

	trap - 0 HUP INT TERM
}

set_off() {
	if ! has_ath11k_modules; then
		error "no ath11k driver modules found under /lib/modules/$(uname -r); this looks like a WIFI-NO firmware"
	fi

	rewrite_config off
	printf 'ath11k modules are blacklisted for the next boot; run reboot to apply. No live unload was performed.\n'
}

set_on() {
	if [ ! -e "$CONFIG_FILE" ]; then
		printf 'No %s found; no blacklist entries to remove.\n' "$CONFIG_FILE"
	else
		rewrite_config on
		printf 'ath11k blacklist entries removed; changes apply on the next boot. No driver was loaded and no reboot was performed.\n'
	fi

	if ! has_ath11k_modules; then
		printf '%s: warning: no ath11k driver modules found under /lib/modules/%s; WiFi will remain unavailable on a WIFI-NO firmware.\n' \
			"$PROGRAM" "$(uname -r)" >&2
	fi
}

show_status() {
	has_drivers=yes
	if ! has_ath11k_modules; then
		has_drivers=no
		printf 'Firmware driver check: ath11k modules NOT found under /lib/modules/%s (WIFI-NO firmware?)\n' "$(uname -r)"
	else
		printf 'Firmware driver check: ath11k modules present under /lib/modules/%s\n' "$(uname -r)"
	fi

	blacklisted=0
	total=0
	printf 'Next-boot configuration (%s):\n' "$CONFIG_FILE"
	for module in $MODULES; do
		total=$((total + 1))
		if is_blacklisted "$module"; then
			printf '  %-12s blacklisted\n' "$module"
			blacklisted=$((blacklisted + 1))
		else
			printf '  %-12s allowed\n' "$module"
		fi
	done

	if [ "$has_drivers" = no ]; then
		printf '  Result: WiFi driver modules are absent from this firmware; blacklist settings have no effect.\n'
	elif [ "$blacklisted" -eq 0 ]; then
		printf '  Result: WiFi driver modules are allowed to load on next boot.\n'
	elif [ "$blacklisted" -eq "$total" ]; then
		printf '  Result: ath11k WiFi driver modules are blocked on next boot.\n'
	else
		printf '  Result: partial blacklist (%d/%d); inspect %s.\n' "$blacklisted" "$total" "$CONFIG_FILE"
	fi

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
