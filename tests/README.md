# Tests (`tests/`)

Self-tests for the **cmas-pws-4g-dragonos** add-on. They validate that the
project is wired to this DragonOS box's defaults (PLMN `001-01`, test IMSI
`001010123456789`, USRP EARFCN `650`, HackRF ZMQ on `tcp://127.0.0.1:2000` at
`11.52e6`, and a scheduled SIB12 Presidential alert `0x1112`) and that it uses
the **existing** system srsRAN without modifying it.

These are configuration/integration checks, not a unit-test framework — plain
bash, no dependencies beyond what the add-on already needs.

## Run

```bash
# everything (layout + config + srsRAN + hackrf + runtime)
sudo tests/run-tests.sh            # equivalently: cmas-test

# offline-safe: skip the runtime checks (no radio needed)
tests/run-tests.sh --static

# only the "is it actually transmitting" checks (needs the cell running)
tests/run-tests.sh --runtime
```

Each suite can also be run on its own:

```bash
tests/test_config.sh
tests/test_srsran.sh
```

Exit status is non-zero if any **critical** check FAILs, so it works in CI or an
installer gate.

## What each suite checks

| Suite | Checks |
|-------|--------|
| `test_layout.sh`  | Project directories, docs, and the HackRF bridge are present. |
| `test_config.sh`  | PLMN `001-01` in eNB/EPC configs; test IMSI in `user_db.csv`; `dl_earfcn = 650`; `sib12` block **and** SIB12 scheduled in `sib1`; `message_id = 0x1112`; `warning_message` ≤ 93 chars. |
| `test_srsran.sh`  | `srsenb`/`srsepc` exist and run; `srsenb` is SIB12-capable (`parse_sib12`); ZMQ RF plugin present; the add-on lives outside the protected srsRAN paths. |
| `test_hackrf.sh`  | `enb_hackrf.conf` uses `device_name = zmq` with `tx_port=...:2000` and `base_srate = 11.52e6`; bridge defaults match; HackRF tooling/python deps available. |
| `test_runtime.sh` | (Only if `srsenb`/`srsepc` are running) processes up, S1 Setup Response, SIB12/CMAS activity in the eNB log. Skipped cleanly when nothing is running. |

## Result legend

- **PASS** — requirement met.
- **FAIL** — critical: the CMAS broadcast will not work as intended. Fix before
  transmitting. Causes a non-zero exit.
- **WARN** — non-fatal: a default differs, an optional tool is missing, or a
  component built by another part of the project isn't in place yet.
- **SKIP** — not applicable in the current state (e.g. runtime checks while the
  cell is stopped).

## Conventions

- Project root is auto-detected; override with `CMAS_ROOT=/path tests/run-tests.sh`.
- Set `NO_COLOR=1` for plain output (logs/CI).
- The expected defaults live at the top of `lib.sh`. **If you change a default
  in `config/`, update `lib.sh` (and the docs) to match** — the tests are the
  executable form of the integration contract in
  [`../docs/AI_CONTEXT.md`](../docs/AI_CONTEXT.md).
