"""Offline-only validator for a proposed VION host network inventory (does not collect or probe)."""
import argparse
import ipaddress
import json
from pathlib import Path
import re

SCHEMA = "magic-vion-loopback-proof/v1"
PHASES = ("namespace-preflight", "pre-install", "pre-art", "post-art")
NS = re.compile(r"net:\[[1-9][0-9]*\]")
LO4 = ipaddress.ip_network("127.0.0.0/8")
LO6 = ipaddress.ip_network("::1/128")
MCAST6 = ipaddress.ip_network("ff00::/8")
# Fields allowed by the expected iproute2 loopback-route layout. Reject future unfamiliar
# attributes as unverified, particularly gateway/via/nexthops/nhid/encap (not in this list).
ROUTE_KEYS = {"dev", "dst", "flags", "metric", "pref", "prefsrc", "protocol", "scope", "table", "type"}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def rows(value, label):
    require(type(value) is list and all(type(row) is dict for row in value), f"Invalid or missing {label}")
    return value


def validate_ips(inventory):
    links = rows(inventory.get("links"), "ip link output")
    require(len(links) == 1, "Expected exactly one interface (even a down second link fails)")
    link = links[0]
    require(link.get("ifname") == "lo" and link.get("link_type") == "loopback"
            and type(link.get("flags")) is list and {"LOOPBACK", "UP"}.issubset(link["flags"]),
            "Only the actual active loopback interface is allowed")

    addresses = rows(inventory.get("addresses"), "ip address output")
    require(len(addresses) == 1 and addresses[0].get("ifname") == "lo", "Unexpected interface addressing")
    ipv4 = False
    for addr in rows(addresses[0].get("addr_info"), "loopback address list"):
        version = {"inet": 4, "inet6": 6}.get(addr.get("family"))
        require(version is not None and addr.get("scope") == "host"
                and type(addr.get("prefixlen")) is int and type(addr.get("local")) is str,
                "Non-host or malformed loopback address")
        info = ipaddress.ip_interface(f"{addr['local']}/{addr['prefixlen']}")
        limit = LO4 if version == 4 else LO6
        require(info.version == version and info.network.subnet_of(limit), "Address or prefix is not loopback")
        ipv4 |= info.ip == ipaddress.ip_address("127.0.0.1")
    require(ipv4, "The explicit local IPv4 ADB endpoint needs 127.0.0.1")

    for version, key, limit in ((4, "routes4", LO4), (6, "routes6", LO6)):
        for route in rows(inventory.get(key), f"IPv{version} all-tables route output"):
            require(set(route).issubset(ROUTE_KEYS) and route.get("dev") == "lo",
                    "Unexpected route attribute/device (no gateway, tunnel or forwarding)")
            require(type(route.get("dst")) is str and route["dst"] != "default",
                    "Missing destination or default route")
            dst = ipaddress.ip_network(route["dst"], strict=True)
            require(dst.version == version, "Route appeared in the wrong address family")
            expected_local = dst.subnet_of(limit) and route.get("type", "unicast") in ("unicast", "local", "broadcast")
            multicast = (version == 6 and dst == MCAST6 and route.get("type") == "multicast"
                         and route.get("table") in ("local", 255) and route.get("protocol") == "kernel")
            require(expected_local or multicast, "Non-loopback destination")
            source = route.get("prefsrc")
            require(source is None or ipaddress.ip_address(source) in limit, "Non-loopback preferred source")


def validate(proof):
    require(type(proof) is dict and proof.get("schema") == SCHEMA, "Wrong proof schema")
    phase = proof.get("phase")
    require(phase in PHASES, "Unknown proof phase")
    host, current = proof.get("hostNet"), proof.get("workerNet")
    require(type(host) is str and NS.fullmatch(host) and type(current) is str and NS.fullmatch(current) and host != current,
            "Host and worker must be distinct measured namespaces")
    worker = proof.get("worker")
    require(type(worker) is dict and type(worker.get("uid")) is int and worker["uid"] > 0
            and type(worker.get("noNewPrivs")) is int and worker["noNewPrivs"] == 1,
            "Worker must be unprivileged with NoNewPrivs on")
    for key in ("capEff", "capPrm", "capInh", "capBnd", "capAmb"):
        raw = worker.get(key)
        require(type(raw) is str and re.fullmatch(r"[0-9a-fA-F]{16}", raw) and int(raw, 16) == 0,
                f"Worker retained or omitted {key}")
    inventory = proof.get("ip")
    require(type(inventory) is dict, "Missing raw kernel inventory")
    validate_ips(inventory)

    observed = proof.get("processes")
    names = {"controller"} if phase == "namespace-preflight" else {"controller", "adb", "qemu"}
    require(type(observed) is dict and set(observed) == names, "Missing phase-specific actual process identities")
    pids = set()
    for name in names:
        row = observed[name]
        require(type(row) is dict and row.get("net") == current and type(row.get("pid")) is int and row["pid"] > 1,
                f"Invalid PID or namespace for {name}")
        pids.add(row["pid"])
    require(len(pids) == len(names), "Process IDs are not distinct")
    adb = proof.get("adbListener")
    if phase == "namespace-preflight":
        require(adb is None, "No-emulator feasibility must not claim a running ADB server")
    else:
        require(type(adb) is dict and adb.get("pid") == observed["adb"]["pid"]
                and adb.get("address") == "127.0.0.1" and adb.get("port") == 5037,
                "Expected the actual ADB process listening exactly on its own loopback")
    return phase


def validate_session(proofs):
    require(type(proofs) is list and len(proofs) == len(PHASES), "Require all four host stages")
    require(tuple(validate(proof) for proof in proofs) == PHASES, "Host stages must be complete and ordered")
    first = proofs[0]
    for proof in proofs[1:]:
        require((proof["hostNet"], proof["workerNet"], proof["worker"]["uid"], proof["processes"]["controller"]) ==
                (first["hostNet"], first["workerNet"], first["worker"]["uid"], first["processes"]["controller"]),
                "Cannot combine stitched host/namespace/controller inventories")
        require(proof["processes"] == proofs[1]["processes"], "Owned emulator or ADB identity changed mid-session")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("proof", type=Path)
    args = cli.parse_args()
    capture = json.loads(args.proof.read_text(encoding="utf-8"))
    if type(capture) is list:
        validate_session(capture)
        phase = "four-stage session"
    else:
        phase = validate(capture)
    print(f"{phase}: supplied passive host inventory meets the loopback rules; not an Android receipt.")
