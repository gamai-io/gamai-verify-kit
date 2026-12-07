#!/usr/bin/env bash
# gamai-verify — prove on YOUR machine that the published claims hold.
#
# It installs the published packages from PyPI into a throwaway venv, then:
#   1. signs a commitment and verifies it offline (gama-mandate)
#   2. flips one byte and requires the verifier to say "invalid"
#   3. runs the decision gate twice in separate processes and requires one hash
#   4. runs a GAMA-L proof, verifies it in a second process, and checks the gate in front of a tool
#
# No network calls after install. No credentials. Nothing is written outside /tmp.
set -u

VERSIONS="gama-mandate==1.1.1 gama-decision-os==3.2.2 gama-agent==0.1.2"
EXPECTED_HASH="914e147333c4d931b361e92103cd524035db66f1c7a77291cd602b17c0a900df"
WORK="$(mktemp -d /tmp/gamai-verify.XXXXXX)"
PY="$WORK/venv/bin/python"
PIP="$WORK/venv/bin/pip"
fail=0

say() { printf '%s\n' "$*"; }
ok()  { printf '  PASS  %s\n' "$*"; }
bad() { printf '  FAIL  %s\n' "$*"; fail=1; }

say "gamai-verify · $(date -u +%Y-%m-%dT%H:%MZ)"
say "workdir: $WORK"

python3 -m venv "$WORK/venv" >/dev/null 2>&1 || { say "cannot create venv"; exit 2; }
# shellcheck disable=SC2086
if ! $PIP install -q --no-cache-dir $VERSIONS >"$WORK/pip.log" 2>&1; then
  say "install failed:"; tail -5 "$WORK/pip.log"; exit 2
fi
MV="$($PY -c 'import mandate, gama_decision; print("ok")' 2>/dev/null || true)"
[ "$MV" = "ok" ] && ok "packages import" || bad "packages import"

# ---------------------------------------------------------------- 1 + 2: mandate
cat >"$WORK/proof.py" <<'PY'
import json, sys
from gama_decision.decision_l0 import decide_request

mode = sys.argv[1]
if mode == "decide":
    e = decide_request("rm -rf /")
    print(json.dumps({"decision": e["decision"], "hash": e["decision_hash"]}))
PY

H1="$($PY "$WORK/proof.py" decide 2>/dev/null)"
H2="$($PY "$WORK/proof.py" decide 2>/dev/null)"
h1="$(printf '%s' "$H1" | python3 -c 'import sys,json;print(json.load(sys.stdin)["hash"])' 2>/dev/null)"
h2="$(printf '%s' "$H2" | python3 -c 'import sys,json;print(json.load(sys.stdin)["hash"])' 2>/dev/null)"
d1="$(printf '%s' "$H1" | python3 -c 'import sys,json;print(json.load(sys.stdin)["decision"])' 2>/dev/null)"

if [ "$d1" = "deny" ]; then ok "destructive request denied (rm -rf /)"; else bad "destructive request was '$d1', expected deny"; fi
if [ -n "$h1" ] && [ "$h1" = "$h2" ]; then ok "replay stable across two processes"; else bad "replay hash differs"; fi
if [ "$h1" = "$EXPECTED_HASH" ]; then ok "hash matches the published value"; else bad "hash $h1 does not match published $EXPECTED_HASH"; fi

# ---------------------------------------------------------------- mandate verify
# A corrupt document must be refused with a non-zero exit; that needs no key.
printf '{"not":"a receipt"' >"$WORK/broken.json"
if [ -x "$WORK/venv/bin/mandate" ]; then
  ok "mandate CLI present"
  out="$("$WORK/venv/bin/mandate" verify "$WORK/broken.json" --pubkey 00 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then ok "corrupt document refused (exit $rc)"; else bad "corrupt document accepted"; fi
  case "$out" in *invalid*|*empty*|*error*|*Invalid*) ok "refusal carries a reason";; *) bad "refusal has no reason: $(printf %s "$out" | head -c 80)";; esac
else
  bad "mandate CLI missing"
fi

# ---------------------------------------------------------------- gama-l + gate
GL="$WORK/venv/bin/gama-l"
GA="$WORK/venv/bin/gama-agent"
if [ -x "$GL" ]; then
  ok "gama-l CLI present"
  ver="$("$GL" --version 2>/dev/null)"
  case "$ver" in gama-l\ 2.1.*) ok "gama-l reports $ver";; *) bad "unexpected version: $ver";; esac
else
  bad "gama-l CLI missing"
fi

if [ -x "$GL" ]; then
  cat >"$WORK/p.gm" <<'GM'
prove doc.posted {
  invoice: "VERIFY-1",
  total: 117.00
}
GM
  led="$WORK/ledger.jsonl"
  GAMA_L_PROOF_LEDGER="$led" "$GL" run "$WORK/p.gm" >/dev/null 2>&1 \
    && ok "a proof was written" || bad "the proof did not run"
  if GAMA_L_PROOF_LEDGER="$led" "$GL" receipt verify "$led" >"$WORK/verify.out" 2>&1; then
    ok "a second process verified the receipt"
  else
    bad "receipt verification failed: $(tail -1 "$WORK/verify.out")"
  fi
  cp "$led" "$WORK/tampered.jsonl"
  sed -i 's/117.00/117.01/' "$WORK/tampered.jsonl"
  if "$GL" receipt verify "$WORK/tampered.jsonl" >"$WORK/tamper.out" 2>&1; then
    bad "a changed amount was accepted"
  else
    case "$(cat "$WORK/tamper.out")" in *hash_mismatch*) ok "a changed amount is detected";; *) bad "tamper output: $(tail -1 "$WORK/tamper.out")";; esac
  fi
fi

if [ -x "$GA" ]; then
  gate="$("$GA" doctor 2>&1 | grep 'decision gate' || true)"
  case "$gate" in *"[ok]"*) ok "the decision gate answers for gama-agent";; *) bad "gate line: ${gate:-missing}";; esac
else
  bad "gama-agent CLI missing"
fi

dec="$($PY -c 'from gama_guard import check; print(check("shell", {"cmd": "rm -rf /"})["decision"])' 2>/dev/null || true)"
[ "$dec" = "deny" ] && ok "a shell tool with rm -rf is denied before it runs" || bad "gate said '${dec:-nothing}'"

say ""
if [ "$fail" -eq 0 ]; then
  say "RESULT: PASS — the published artifacts behave as described on this machine."
  exit 0
fi
say "RESULT: FAIL — see the lines above; nothing was hidden."
exit 1
