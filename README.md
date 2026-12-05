# gamai-verify-kit

One script that proves the published claims on **your** machine, not ours.

It creates a throwaway virtualenv, installs the exact versions from PyPI, and then checks:

1. `gama-decision-os` denies a destructive request (`rm -rf /`) instead of executing it.
2. Two separate processes return the **same decision hash** for the same input.
3. That hash equals the value published in this repository (`EXPECTED_HASH`).
4. The `mandate` CLI exists and refuses a corrupt document with a non-zero exit and a reason.

Nothing is installed system-wide, no credentials are used, and after the install step the checks run offline.

## Run

```bash
bash verify.sh
```

Expected tail:

```
RESULT: PASS — the published artifacts behave as described on this machine.
```

Exit code is `0` on pass, `1` on any failed check, `2` when the environment cannot be prepared.

## What it deliberately does not do

- It does not call any gamAI server.
- It does not hide a failed check: every line is printed as `PASS` or `FAIL`.
- It does not prove security in general. It proves that the specific published behaviours hold here.

## Versions

`gama-mandate==1.0.65`, `gama-decision-os==1.3.0`. When those change, `EXPECTED_HASH` must be updated in the same commit, or the run fails on purpose.
