#!/usr/bin/env python3
"""Compare production Kotlin frame values against an independent Swift-0.45.12 equation trace."""
from math import exp
import json
from pathlib import Path
import sys


def trace(begin, opened, glass, dts):
    value=float(begin)
    velocity=0.0
    target=1.0 if opened else 0.0
    duration=(.46 if glass else .38) if opened else .25
    frequency=7.6/(duration*(.56+.44*abs(target-value)))
    samples=[]
    for seconds in dts:
        dt=min(.06,max(0.0,seconds))
        displacement=value-target
        rate=velocity+frequency*displacement
        damping=exp(-frequency*dt)
        velocity=(velocity-rate*frequency*dt)*damping
        next_value=target+(displacement+rate*dt)*damping
        if abs(next_value-target)<.001:
            next_value=target
            velocity=0.0
        value=next_value
        samples.append(value)
    return samples


rows=[]
for line in Path(sys.argv[1]).read_text().splitlines():
    label,start,opened,glass,times,actual=line.split("|")
    dts=[float(t) for t in times.split(",")]
    got=[float(p) for p in actual.split(",")]
    want=trace(float(start),opened=="true",glass=="true",dts)
    assert len(got)==len(want)
    assert all(0<=p<=1 for p in got)
    error=max(abs(g-w) for g,w in zip(got,want))
    # One IEEE Float32 rounding at a unit-sized progress value.
    assert error <= 1e-7, (label,error)
    rows.append(dict(case=label,frames=len(got),max_progress_error=error))
assert len(rows)==9
print(json.dumps({"scope":"production Android WeeklyShellSpring compared with Swift baseline integrated equation; not a device compositor capture",
                  "frames":sum(row["frames"] for row in rows),
                  "max_progress_error":max(row["max_progress_error"] for row in rows),"trace":rows}, indent=2))
