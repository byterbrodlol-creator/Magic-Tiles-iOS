"""Synthetic proof-checker controls only. Never starts a process, emulator, or network probe."""
from copy import deepcopy
import unittest

from check_vion_loopback_proof import PHASES, validate, validate_session


def sample(phase="pre-art"):
    worker = {key: "0000000000000000" for key in ("capEff", "capPrm", "capInh", "capBnd", "capAmb")}
    worker.update(uid=1001, noNewPrivs=1)
    ns = "net:[4026533007]"
    proof = dict(schema="magic-vion-loopback-proof/v1", phase=phase, hostNet="net:[4026531840]", workerNet=ns,
        worker=worker,
        ip=dict(links=[dict(ifname="lo", link_type="loopback", flags=["LOOPBACK", "UP"])],
                addresses=[dict(ifname="lo", addr_info=[
                    dict(family="inet", local="127.0.0.1", prefixlen=8, scope="host"),
                    dict(family="inet6", local="::1", prefixlen=128, scope="host")])],
                routes4=[dict(type="local", dst="127.0.0.0/8", dev="lo", table="local",
                              protocol="kernel", scope="host", prefsrc="127.0.0.1")],
                routes6=[dict(type="local", dst="::1", dev="lo", table="local", protocol="kernel"),
                         dict(type="multicast", dst="ff00::/8", dev="lo", table="local", protocol="kernel")]),
        processes=dict(controller=dict(pid=120, net=ns)))
    if phase != "namespace-preflight":
        proof["processes"].update(adb=dict(pid=121, net=ns), qemu=dict(pid=122, net=ns))
        proof["adbListener"] = dict(address="127.0.0.1", port=5037, pid=121)
    return proof


class HostLoopbackProof(unittest.TestCase):
    def test_supports_each_distinct_snapshot(self):
        for phase in ("namespace-preflight", "pre-install", "pre-art", "post-art"):
            with self.subTest(phase=phase):
                self.assertEqual(validate(sample(phase)), phase)

    def test_full_session_refuses_stitched_namespace_and_process_snapshots(self):
        session = [sample(phase) for phase in PHASES]
        validate_session(session)
        with self.assertRaises(ValueError):
            validate_session(session[:-1])
        changed = deepcopy(session)
        changed[-1]["workerNet"] = "net:[4026533008]"
        for process in changed[-1]["processes"].values():
            process["net"] = changed[-1]["workerNet"]
        with self.assertRaises(ValueError):
            validate_session(changed)
        changed = deepcopy(session)
        changed[-1]["processes"]["qemu"]["pid"] = 700
        with self.assertRaises(ValueError):
            validate_session(changed)

    def test_down_external_interface_is_still_disallowed(self):
        p = sample()
        p["ip"]["links"].append(dict(ifname="veth0", link_type="ether", flags=[]))
        with self.assertRaises(ValueError):
            validate(p)

    def test_loopback_name_alone_does_not_make_an_interface_local(self):
        p = sample()
        p["ip"]["links"][0]["link_type"] = "ether"
        with self.assertRaises(ValueError):
            validate(p)

    def test_reject_default_routes_in_both_address_families_even_on_lo(self):
        for family, default in (("routes4", "0.0.0.0/0"), ("routes6", "::/0")):
            for dst in ("default", default):
                p = sample()
                p["ip"][family].append(dict(dst=dst, dev="lo"))
                with self.subTest(family=family, dst=dst), self.assertRaises(ValueError):
                    validate(p)

    def test_reject_external_destinations_and_forwarding_attributes(self):
        for route in (dict(dst="10.0.0.0/8", dev="lo"),
                      dict(dst="127.0.0.1", dev="wan0"),
                      dict(dst="127.0.0.1", dev="lo", gateway="127.0.0.2"),
                      dict(dst="127.0.0.1", dev="lo", nhid=64),
                      dict(dst="127.0.0.1", dev="lo", encap="mpls")):
            p = sample()
            p["ip"]["routes4"].append(route)
            with self.subTest(route=route), self.assertRaises(ValueError):
                validate(p)

    def test_address_with_non_loopback_prefix_is_rejected(self):
        p = sample()
        p["ip"]["addresses"][0]["addr_info"][0]["prefixlen"] = 0
        with self.assertRaises(ValueError):
            validate(p)

    def test_no_missing_or_malformed_route_capture(self):
        p = sample()
        del p["ip"]["routes6"]
        with self.assertRaises(ValueError):
            validate(p)
        p = sample()
        p["ip"]["routes4"] = {}
        with self.assertRaises(ValueError):
            validate(p)

    def test_wrong_namespace_outside_adb_or_unbound_qemu_fails(self):
        for name in ("controller", "adb", "qemu"):
            p = sample()
            p["processes"][name]["net"] = p["hostNet"]
            with self.subTest(name=name), self.assertRaises(ValueError):
                validate(p)
        p = sample()
        p["hostNet"] = p["workerNet"]
        with self.assertRaises(ValueError):
            validate(p)

    def test_privilege_retention_fails(self):
        for key, value in (("uid", 0), ("noNewPrivs", 0), ("capBnd", "0000000000200000")):
            p = sample()
            p["worker"][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate(p)

    def test_adb_listener_must_be_measured_local_and_owned(self):
        for key, value in (("address", "0.0.0.0"), ("pid", 700), ("port", 5038)):
            p = sample()
            p["adbListener"][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate(p)
        p = deepcopy(sample())
        p["phase"] = "namespace-preflight"
        with self.assertRaises(ValueError):
            validate(p)


if __name__ == "__main__":
    unittest.main()
