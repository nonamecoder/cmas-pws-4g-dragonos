# Tests (`tests/`)

Self-tests for the **cmas-pws-4g-dragonos** add-on. They validate that the
project is wired to this DragonOS box's defaults (PLMN `001-01`, SIM database
at `/etc/srsran/user_db.csv`, EARFCN `822`, HackRF ZMQ on `tcp://127.0.0.1:2000`
at `11.52e6`, and a scheduled SIB12 Presidential alert `0x1112`) and that it
uses the **existing** system srsRAN without modifying it.

These are configuration/integration checks, not a unit-test framework — plain
bash, no dependencies beyond what the add-on already needs.

## Run

```bash
# everything (layout + config + srsRAN + hackrf + software E2E + runtime)
sudo tests/run-tests.sh            # equivalently: cmas4g-test

# offline-safe: skip the runtime and software-E2E checks (no radio needed)
tests/run-tests.sh --static

# only the software end-to-end ZMQ verify (no RF; needs root + srsRAN)
sudo tests/run-tests.sh --verify   # equivalently: sudo tests/zmq_verify_4g.sh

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
| `test_layout.sh`  | Project directories, docs, command wrappers, and the HackRF bridge are present; every shipped shell script parses (`bash -n`) and every `hackrf/*.py` compiles. |
| `test_config.sh`  | PLMN `001-01` in eNB/EPC configs; `db_file` points to `/etc/srsran/user_db.csv` (not inside the repo); `dl_earfcn = 822`; `sib12` block **and** SIB12 scheduled in `sib1`; `message_id = 0x1112`; `warning_message` ≤ 93 chars; `set_plmn` round-trip on temp config copies. |
| `test_serial.sh`  | Serial-number auto-increment: per-message-id bases, increment, 10-bit update-number wrap 1023→0, per-type independence, `set_serial` — all against a temp `sib.conf` + temp state dir. |
| `test_bands.sh`   | EARFCN helpers (`earfcn_band`/`earfcn_dl_mhz`/`earfcn_dl_hz`/`earfcn_label`, invalid EARFCN rejection) and `config/switch_band.sh` presets (including bands 3 and 28) / explicit EARFCN / error handling against a temp config dir. |
| `test_ux_safety.sh` | UX/safety contract: `--help` exits 0 on every `bin/cmas4g-*` command; RF confirmation gate (TTY `YES`, `-y`, `CMAS_ASSUME_CAGE=1`, non-interactive refusal); `verify_cmas.sh` exit-code logic against a temp broken tree; clock-source rewrite on a temp config; capture default path under `/tmp`. |
| `test_srsran.sh`  | `srsenb`/`srsepc` exist and run; `srsenb` is SIB12-capable (`parse_sib12`); ZMQ RF plugin present; the add-on lives outside the protected srsRAN paths. |
| `test_hackrf.sh`  | `enb_hackrf.conf` uses `device_name = zmq` with `tx_port=...:2000` and `base_srate = 11.52e6`; bridge defaults match; bridge `float_to_int8` data path (interleave/clip/auto-peak); bridge `-o FILE --max-seconds` capture mode against a ZMQ loopback server; `hackrf_transfer` RX capture (`-r`) available; HackRF tooling/python deps available. |
| `test_bridge_capture.sh` | Deeper bridge capture suite over a ZMQ loopback (`zmq_loopback_server.py`, no RF/hardware/root): `--max-seconds` stops cleanly (exit 0), `.bin` size byte-exact for the requested signal duration, capture nonzero, malformed frames skipped without crashing. |
| `zmq_verify_4g.sh` | Software-only end-to-end verify (no RF, needs root + srsRAN): starts a real srsEPC+srsENB cell on the ZMQ profile, captures I/Q via the bridge, checks size/power, decodes SIB1 offline with `pdsch_ue` and verifies the configured PLMN inside it. Self-skips when root/binaries are missing or a cell is already running. Run via `run-tests.sh --verify`. |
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
