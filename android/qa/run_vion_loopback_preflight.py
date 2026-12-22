"""One bounded host-only loopback feasibility check. No SDK, ADB, QEMU, guest, or remote probes."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys

from check_vion_loopback_proof import SCHEMA, validate

BASE_ENV = {
    "PATH": "/usr/sbin:/usr/bin:/sbin:/bin",
    "LC_ALL": "C",
    "PYTHONDONTWRITEBYTECODE": "1",
}
TARGETS = ("/run", "/tmp")
KVM_GET_API_VERSION = 0xAE00  # Linux system ioctl only, not KVM_CREATE_VM.


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def identity():
    return {kind: os.readlink(f"/proc/self/ns/{kind}") for kind in ("net", "mnt")}


def devices():
    stat_devs = {target: os.stat(target).st_dev for target in TARGETS}
    return stat_devs


def run(argv):
    return subprocess.run(argv, check=True, stdin=subprocess.DEVNULL, env=BASE_ENV, close_fds=True, timeout=5)


def capture(ip, args, out, stem):
    p = subprocess.run([ip, *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, close_fds=True, timeout=5)
    (out / f"{stem}.json").write_bytes(p.stdout)
    (out / f"{stem}.stderr.txt").write_bytes(p.stderr)
    require(p.returncode == 0, f"{stem} returned {p.returncode}")
    return json.loads(p.stdout)


def syscall_probe(out):
    evidence = {"device": "/dev/kvm", "requestedIoctl": "KVM_GET_API_VERSION", "createdVm": False}
    try:
        # Never change mode, ownership, groups, or ACLs. This is the ordinary runner UID.
        fd = os.open("/dev/kvm", os.O_RDWR | os.O_CLOEXEC)
        try:
            require(stat.S_ISCHR(os.fstat(fd).st_mode), "/dev/kvm is not a character device")
            evidence["apiVersion"] = fcntl.ioctl(fd, KVM_GET_API_VERSION, 0)
        finally:
            os.close(fd)
    except OSError as exc:
        evidence.update(errno=exc.errno, error=exc.strerror)
        write_json(out / "kvm-api.json", evidence)
        raise RuntimeError(f"Existing runner KVM access unavailable (errno {exc.errno}); HOLD") from exc
    write_json(out / "kvm-api.json", evidence)
    require(evidence["apiVersion"] == 12, "Unrecognized KVM API version; HOLD")


def namespaces_only(ctx, out):
    current = identity()
    require(os.geteuid() == 0, "Bootstrap has no existing local setup privilege; HOLD")
    require(all(current[k] != ctx["hostNamespaces"][k] for k in current),
            "Refusing setup outside BOTH private namespaces")
    require(os.path.realpath("/var/run") == "/run", "Unrecognized host socket directory; HOLD")
    # unshare set mount propagation recursively private before this bootstrap.
    for target, mode in (("/run", "0755"), ("/tmp", "1777")):
        run([ctx["tools"]["mount"], "-t", "tmpfs", "-o", f"size=16m,mode={mode},nosuid,nodev,noexec",
             "tmpfs", target])
    run([ctx["tools"]["ip"], "link", "set", "dev", "lo", "up"])
    argv = [ctx["tools"]["setpriv"], "--reuid", str(ctx["uid"]), "--regid", str(ctx["gid"]),
            "--groups", ",".join(map(str, ctx["groups"])), "--inh-caps=-all", "--ambient-caps=-all",
            "--bounding-set=-all", "--no-new-privs", "--", ctx["tools"]["python"],
            str(Path(__file__).resolve()), "worker", str(out)]
    os.execve(argv[0], argv, dict(BASE_ENV, HOME="/tmp", TMPDIR="/tmp"))


def worker(ctx, out):
    ns = identity()
    require(all(ns[k] != ctx["hostNamespaces"][k] for k in ns), "Worker unexpectedly in host namespace")
    require(os.getuid() == os.geteuid() == ctx["uid"] > 0 and
            os.getgid() == os.getegid() == ctx["gid"] and set(os.getgroups()) == set(ctx["groups"]),
            "Unexpected effective identity or supplementary group")
    require(set(os.environ) == (set(BASE_ENV) | {"HOME", "TMPDIR"}), "Unexpected inherited environment")
    write_json(out / "worker-identity.json", {"pid": os.getpid(), "namespaces": ns,
        "outerHostDistinct": True, "environmentKeys": sorted(os.environ), "groups": os.getgroups()})

    status = {}
    for line in Path("/proc/self/status").read_text().splitlines():
        key, _, value = line.partition(":")
        if key in {"Uid", "Gid", "Groups", "NoNewPrivs", "CapEff", "CapPrm", "CapInh", "CapBnd", "CapAmb"}:
            status[key] = value.strip()
    write_json(out / "worker-status.json", status)
    require(int(status["NoNewPrivs"]) == 1 and
            all(int(status[k], 16) == 0 for k in ("CapEff", "CapPrm", "CapInh", "CapBnd", "CapAmb")),
            "Worker retained capabilities or can gain privileges; HOLD")
    fds = {}
    for fd in os.listdir("/proc/self/fd"):
        try:
            fds[fd] = os.readlink(f"/proc/self/fd/{fd}")
        except FileNotFoundError:  # an ephemeral procfs directory FD may already be gone
            pass
    write_json(out / "worker-fds.json", fds)
    require(set(fds) == {"0", "1", "2"} and all(not v.startswith("socket:") for v in fds.values()),
            "Unexpected inherited descriptor or socket; HOLD")

    mounts = {}
    for target in TARGETS:
        parts = [line for line in Path("/proc/self/mountinfo").read_text().splitlines()
                 if line.split(" - ", 1)[0].split()[4] == target and
                 line.split(" - ", 1)[0].split()[2] ==
                    f"{os.major(os.stat(target).st_dev)}:{os.minor(os.stat(target).st_dev)}"]
        require(len(parts) == 1, f"Could not identify the active private mount {target}")
        mounts[target] = parts[0]
    write_json(out / "private-mounts.json", mounts)
    devs = devices()
    require(all(devs[t] != ctx["hostDevices"][t] for t in TARGETS), "Host /run or /tmp leaked into worker")
    require(all(line.split(" - ", 1)[1].split()[0] == "tmpfs" and
                not any(part.startswith(("shared:", "master:", "propagate_from:"))
                        for part in line.split(" - ", 1)[0].split()[6:])
                for line in mounts.values()), "Socket directories are not fresh private tmpfs")
    ip = ctx["tools"]["ip"]
    inventory = {key: capture(ip, argv, out, f"ip-{key}") for key, argv in (
        ("links", ["-j", "-details", "link", "show"]), ("addresses", ["-j", "address", "show"]),
        ("routes4", ["-j", "-4", "route", "show", "table", "all"]),
        ("routes6", ["-j", "-6", "route", "show", "table", "all"]))}
    proof = dict(schema=SCHEMA, phase="namespace-preflight", hostNet=ctx["hostNamespaces"]["net"],
        workerNet=ns["net"], processes={"controller": {"pid": os.getpid(), "net": ns["net"]}},
        worker=dict(uid=os.getuid(), noNewPrivs=int(status["NoNewPrivs"]),
            **{key: status[key[0].upper() + key[1:]]
               for key in ("capEff", "capPrm", "capInh", "capBnd", "capAmb")}), ip=inventory)
    write_json(out / "namespace-preflight.json", proof)
    validate(proof)
    print("Passive loopback inventory succeeded. Probing existing KVM API access only.", flush=True)
    syscall_probe(out)


def host(out):
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    require(all(not out.is_relative_to(Path(target)) for target in TARGETS),
            "Use the normal GitHub runner temp directory outside the masked /run and /tmp")
    uid, gid = os.getuid(), os.getgid()
    require(uid == os.geteuid() > 0, "Use the existing unprivileged GitHub runner UID")
    tools = {name: shutil.which(name, path=BASE_ENV["PATH"])
             for name in ("sudo", "timeout", "unshare", "ip", "mount", "setpriv")}
    tools["python"] = str(Path(sys.executable).resolve())
    ns, hostdevs = identity(), devices()
    groups = {gid}
    try:
        kvm_group = os.stat("/dev/kvm").st_gid
        if kvm_group in os.getgroups():  # retain only prior membership, never add access
            groups.add(kvm_group)
    except FileNotFoundError:
        pass  # the unprivileged probe will independently report the missing node
    ctx = dict(uid=uid, gid=gid, groups=sorted(groups), tools=tools, hostNamespaces=ns, hostDevices=hostdevs)
    write_json(out / "host-input.json", ctx)
    require(all(tools.values()), "Existing runner lacks required CLI tools; HOLD without installing/reconfiguring")
    command = [tools["sudo"], "-n", "--", tools["timeout"], "--signal=TERM", "--kill-after=4s", "35s",
               tools["unshare"], "--net", "--mount", "--propagation", "private", "--",
               tools["python"], str(Path(__file__).resolve()), "bootstrap", str(out)]
    code = None
    try:
        with (out / "preflight.log").open("wb") as log:
            code = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT,
                                  env=BASE_ENV, close_fds=True, timeout=45).returncode
    finally:
        worker_done = None
        worker_receipt = out / "worker-identity.json"
        if worker_receipt.is_file():
            observed = json.loads(worker_receipt.read_text(encoding="utf-8"))
            try:
                worker_done = os.readlink(f"/proc/{int(observed['pid'])}/ns/net") != observed["namespaces"]["net"]
            except FileNotFoundError:  # no remaining handle to this owned worker PID
                worker_done = True
        post = {"exitCode": code, "hostNamespacesUnchanged": identity() == ns,
                "hostMountDevicesUnchanged": devices() == hostdevs,
                "ownedWorkerExited": worker_done, "namedNamespaceOrSocketCreated": False,
                "emulatorOrGuestStarted": False}
        write_json(out / "teardown.json", post)
    require(code == 0, "Host preflight not accepted; see preflight.log/raw receipts; HOLD")
    require(post["hostNamespacesUnchanged"] and post["hostMountDevicesUnchanged"] and worker_done is True,
            "Incomplete namespace teardown; HOLD")
    require(validate(json.loads((out / "namespace-preflight.json").read_text())) == "namespace-preflight",
            "Missing host namespace proof")
    require(json.loads((out / "kvm-api.json").read_text()).get("apiVersion") == 12, "KVM capability unverified")
    print("Host-only feasibility PASS (loopback + existing KVM GET_API_VERSION + teardown); no Android witness.")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("phase", choices=("host", "bootstrap", "worker"))
    cli.add_argument("out", type=Path)
    a = cli.parse_args()
    out = a.out.resolve()
    try:
        if a.phase == "host":
            host(out)
        else:
            ctx = json.loads((out / "host-input.json").read_text(encoding="utf-8"))
            if a.phase == "bootstrap":
                namespaces_only(ctx, out)
            else:
                worker(ctx, out)
    except (OSError, RuntimeError, subprocess.SubprocessError, ValueError, KeyError) as exc:
        print(f"HOLD: {exc}", file=sys.stderr, flush=True)
        sys.exit(1)
