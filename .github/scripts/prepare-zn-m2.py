"""Apply ZN-M2 factory defaults in the checked-out ImmortalWrt tree."""

import hashlib
import os
import re
import subprocess
from pathlib import Path


def password(name):
    value = os.environ.pop(name, "")
    if not value or "\n" in value or "\r" in value:
        raise SystemExit(f"zn-m2: {name} must be a nonempty single line")
    return value.encode()


def configure_wifi():
    ssid = os.environ["WRT_SSID"]
    if ssid != "zn-m2":
        raise SystemExit("Unexpected ZN-M2 SSID")
    secret = password("WIFI_PASSWORD")
    if re.fullmatch(rb"[a-fA-F0-9]{64}", secret):
        psk = secret.decode()
    elif 8 <= len(secret) <= 63:
        psk = hashlib.pbkdf2_hmac("sha1", secret, ssid.encode(), 4096, 32).hex()
    else:
        raise SystemExit("WIFI_PASSWORD must be 8-63 bytes or 64 hex digits")

    # Override both radios at generation time, including board-specific defaults.
    path = Path("package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc")
    source = path.read_text()
    for field, value in (("ssid", ssid), ("encryption", "psk2+ccmp"), ("key", psk)):
        prefix = "set ${si}." + field + "="
        source, count = re.subn(
            "^" + re.escape(prefix) + ".*$", prefix + f"'{value}'", source, flags=re.M
        )
        if count != 1:
            raise SystemExit(f"Unexpected mac80211.uc template for {field}")
    path.write_text(source)


def root_password_hash():
    # An unset GitHub secret expands to an empty string. Keep the factory password empty.
    if not os.environ.get("ROOT_PASSWORD"):
        return ""
    secret = password("ROOT_PASSWORD")
    hashed = subprocess.run(
        ["openssl", "passwd", "-6", "-stdin"],
        input=secret + b"\n", stdout=subprocess.PIPE, check=True,
    ).stdout.decode().strip()
    if not re.fullmatch(r"\$6\$[./0-9A-Za-z]{1,16}\$[./0-9A-Za-z]{86}", hashed):
        raise SystemExit("Failed to generate a single SHA-512 crypt hash")
    return hashed


def configure_root():
    hashed = root_password_hash()
    path = Path("package/base-files/files/etc/shadow")
    shadow, count = re.subn(r"^root:[^:]*:", f"root:{hashed}:", path.read_text(), flags=re.M)
    if count != 1:
        raise SystemExit("Expected exactly one root entry in /etc/shadow")
    path.write_text(shadow)


if __name__ == "__main__":
    if os.environ["WRT_CONFIG"] == "ZN-M2-WIFI-YES":
        configure_wifi()
    elif os.environ["WRT_CONFIG"] != "ZN-M2-WIFI-NO":
        raise SystemExit("Unexpected ZN-M2 build profile")
    configure_root()
