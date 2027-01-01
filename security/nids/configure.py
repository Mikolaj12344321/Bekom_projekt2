#!/usr/bin/env python3
"""Dopasowanie dystrybucyjnego YAML Suricata 7 do dwóch niezależnych TAP."""
from pathlib import Path
import yaml

path = Path("/etc/suricata/suricata.yaml")
cfg = yaml.safe_load(path.read_text())
assert isinstance(cfg, dict)
groups = cfg["vars"]["address-groups"]
groups.update(
    {
        "HOME_NET": "[10.10.10.0/24,10.10.20.0/24]",
        "EXTERNAL_NET": "!$HOME_NET",
        "DNS_SERVERS": "[10.10.10.10,10.10.20.53]",
        "HTTP_SERVERS": "[10.10.10.20,10.10.20.10]",
        "BEKOM_BLUE": "10.10.20.0/24",
        "BEKOM_RED_MGMT": "[10.10.40.0/24,10.10.50.0/24]",
    }
)
cfg["default-rule-path"] = "/var/lib/suricata/rules"
cfg["rule-files"] = ["suricata.rules", "/etc/suricata/bekom.rules"]
cfg["default-log-dir"] = "/var/log/suricata"
cfg["runmode"] = "workers"
cfg["af-packet"] = [
    {
        "interface": name,
        "threads": 1,
        "cluster-id": cluster,
        "cluster-type": "cluster_flow",
        "defrag": True,
        "use-mmap": True,
        "tpacket-v3": True,
        "ring-size": 2048,
        # Mirrored veth TX frames may carry partial checksums.
        "checksum-checks": "no",
    }
    for name, cluster in (("mon0", 91), ("mon1", 92))
]
# Na jednym TAP widzimy ramki z access oraz trunk (różny tagging).
# Nie łączymy powtórzeń tego samego przepływu z dwóch różnych TAP.
cfg.setdefault("vlan", {})["use-for-tracking"] = False
cfg.setdefault("livedev", {})["use-for-tracking"] = True
cfg.setdefault("stream", {})["checksum-validation"] = False
if cfg.get("capture") is None:
    cfg["capture"] = {}
cfg["capture"]["disable-offloading"] = False
cfg.setdefault("app-layer", {}).setdefault("protocols", {}).setdefault("smb", {})["enabled"] = True
cfg["outputs"] = [
    {
        "eve-log": {
            "enabled": True,
            "filetype": "regular",
            "filename": "eve.json",
            "threaded": False,
            "community-id": True,
            "types": [
                {"alert": {"payload": False, "payload-printable": False,
                           "packet": False, "http-body": False, "http-body-printable": False}},
                "dns", {"tls": {"extended": True}}, "http", "smb", "anomaly", "flow",
            ],
        }
    },
    {"stats": {"enabled": True, "filename": "stats.log", "totals": True, "threads": False}},
]
path.write_text("%YAML 1.1\n---\n" + yaml.safe_dump(cfg, sort_keys=False))
