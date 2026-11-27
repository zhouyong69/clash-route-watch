#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
xcrun swiftc -module-cache-path "${TMPDIR:-/tmp}/route-watch-swift-cache" native/{Core,CoreChecks}.swift -o "$out/check"
python3 - "$out" <<'PY'
import json, sys, subprocess
from pathlib import Path
import route_watch
p=Path(sys.argv[1])
rules=[dict(match=k,value=v,require_all=['Node','Group']) for k,v in [('exact','example.com'),('suffix','example.com'),('keyword','api')]]
rows=[dict(id=str(i),metadata=m,chains=c) for i,(m,c) in enumerate([
    ({'host':'Example.com.'},['DIRECT']),({'sniffHost':'API.example.com'},['Group']),({'host':'badexample.com'},[]),({},[]),({'host':'example.com'},['Node','Group'])])]
(p/'config.json').write_text(json.dumps(dict(checks=rules)))
(p/'snapshot.json').write_text(json.dumps(dict(connections=rows)))
expected={c['id']+'|'+','.join(sorted(missing)) for _,_,_,missing,c in route_watch.inspect(rows,rules)}
actual=subprocess.check_output([p/'check',p/'config.json',p/'snapshot.json'],text=True).splitlines()
assert set(actual)==expected|{'OK'},(actual,expected)
print('Swift event lifecycle and Python matcher parity passed.')
PY
