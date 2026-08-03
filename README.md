# cmas-pws-4g-dragonos

Portable **CMAS / ETWS (Public Warning System) broadcast add-on** for DragonOS,
built on top of the **already-installed system srsRAN 4G** (v23.4.0, ZeroMQ
enabled). It broadcasts a 4G/LTE cell that carries a **SIB12 CMAS warning
message** so a CMAS-capable test handset shows an emergency alert.

This add-on **reuses** the existing srsRAN install. It does **not** rebuild or
modify srsRAN:

- It runs the system `srsenb` and `srsepc` as-is (found on `PATH`:
  `/usr/bin` on the DragonOS deb layout, `/usr/local/bin` on source builds).
- It keeps its own configs under `config/` and never edits the
  `/etc/srsran/*` defaults or `/usr/src/srsRAN_4G/`.

**Developed by Ayyappan Rajesh** — [linkedin.com/in/ayyappan-rajesh](https://www.linkedin.com/in/ayyappan-rajesh/)  
**DragonOS integration by Cemaxecuter** — [cemaxecuter]([https://cemaxecuter.com/](https://github.com/alphafox02))

> **AUTHORIZED SECURITY RESEARCH ONLY.** Transmitting a cellular signal over the
> air without authorization is illegal in essentially every jurisdiction. Run
> only inside a Faraday cage / RF-shielded enclosure with attenuated, low-gain
> output. See [`docs/SAFETY_AND_LEGAL.md`](docs/SAFETY_AND_LEGAL.md).

## What it does

```
                          +-------------------+
  CMAS message  ---->     |   srsENB (SIB12)  |  encodes a real 3GPP SIB12
  (config/sib.conf)       |   + srsEPC core   |  warning message, broadcasts it
                          +---------+---------+
                                    |
            +-----------------------+------------------------+
            |                                                |
      USRP B210 path                                   HackRF path
   (direct UHD, EARFCN 650)                  (srsENB ZMQ -> bridge -> HackRF)
   DL 1935 MHz / Band 2                        tcp://127.0.0.1:2000, 11.52 MHz
            |                                                |
            +--------------------> over the air <------------+
                                    (Faraday cage)
                                         |
                               CMAS-capable handset
                            shows "WIRELESS EMERGENCY ALERT - DRAGONOS"
```

## Features

- **SIB12 CMAS broadcast** from `config/sib.conf`
- **USRP B210** (direct UHD) and **HackRF One** (via ZMQ bridge) RF paths
- **Typed RF confirmation gate** — every RF start (menu or CLI) requires typing
  `YES` on a TTY; bypass with `-y/--yes` or `CMAS_ASSUME_CAGE=1` for automation
- **Serial-number auto-increment** — every broadcast increments the 10-bit update number in `serial_num` (1024 values per alert type, wraps 1023→0) so handsets treat repeats as new alerts
- **PLMN / band switching** via `config/switch_band.sh` and the menu — presets
  for bands 2, 3, 4, 5, 7, 12, 13, 28 and 66
- **Clock source selection** for the USRP path (`internal`/`external`/`gpsdo`)
  via the menu (option 8), `CMAS_CLOCK`, or `clock_source=` in `device_args`
- **Pidfile-based stop** — start records pids in `/tmp/cmas4g_*.pid`; stop kills
  exactly those (verified against `/proc`), with a warned `pkill` fallback
- **Interactive menu (`cmas4g-menu`)** — live status; start/stop; alert message, type and serial numbers; band/EARFCN; PLMN; RF backend and clock; logs; tests; verify; .bin generation and replay
- **HackRF .bin generation / replay** — `cmas4g-generate-bin` captures srsENB ZMQ I/Q to `hackrf-tx-files/`; `cmas4g-transmit-bin` loops a saved file on the HackRF
- **Self-test suite** — `tests/run-tests.sh` validates layout, config, srsRAN, HackRF path, and runtime
- **`--help` on every command** — each `cmas4g-*` command prints usage and exits 0 on `-h`/`--help`

## Default test parameters (this DragonOS box)

| Parameter            | Value                                       |
|----------------------|---------------------------------------------|
| PLMN                 | `001-01` (MCC `001`, MNC `01`) — test PLMN  |
| SIM database         | stock `/etc/srsran/user_db.csv` (add your SIM; repo ships `config/user_db.csv.example`) |
| USRP B210 band       | EARFCN `650` → DL 1935 MHz, Band 2 FDD     |
| HackRF ZMQ tx_port   | `tcp://127.0.0.1:2000`                       |
| HackRF base_srate    | `11.52e6` (= `hackrf_transfer -s 11520000`) |
| CMAS message         | `WIRELESS EMERGENCY ALERT - DRAGONOS`      |
| CMAS message id      | `0x1112` (Presidential — cannot be silenced)|

## Layout

| Path          | Purpose                                                          |
|---------------|------------------------------------------------------------------|
| `bin/`        | `cmas4g-*` command shortcuts installed to `/usr/local/bin`       |
| `config/`     | srsRAN configs: `enb*.conf`, `epc.conf`, `sib.conf`, `rr.conf`, `rb.conf`, `user_db.csv.example`, band switching |
| `hackrf/`     | ZMQ→HackRF bridge (`zmq_to_hackrf_pipe.py`) and HackRF scripts   |
| `hackrf-tx-files/` | Pre-generated and captured HackRF-playable `.bin` files with JSON sidecars |
| `scripts/`    | start / stop / verify / update helper scripts                    |
| `docs/`       | guides (start here: [`docs/README.md`](docs/README.md))          |
| `tests/`      | install / config / runtime self-tests (`tests/run-tests.sh`)     |
| `install.sh`  | installer — links `cmas4g-*` commands into `/usr/local/bin`, runs self-tests |
| `bin/cmas4g-menu` | interactive control menu (installed as `cmas4g-menu`)                |

## Command reference

`install.sh` links these wrappers into `/usr/local/bin` (thin wrappers over
`scripts/` — see `bin/`):

| Command | Purpose |
|---------|---------|
| `cmas4g-menu`   | interactive control menu (start/stop, message, type, serials, band, PLMN, RF backend and clock, logs, tests, .bin generation/replay) |
| `cmas4g-start [usrp\|hackrf] [-y]` | start srsEPC + srsENB with the SIB12 CMAS config (default `usrp`; `hackrf` uses the ZMQ profile and launches the HackRF TX stage). Asks for a typed `YES` before transmitting; `-y`/`--yes` or `CMAS_ASSUME_CAGE=1` skips the gate |
| `cmas4g-stop`   | stop srsENB, srsEPC, `hackrf_transfer` and the ZMQ bridge (pidfile-first, warned `pkill` fallback) |
| `cmas4g-restart [usrp\|hackrf] [-y]` | stop + start again (optionally switching RF mode; default: persisted mode) |
| `cmas4g-verify` | audit install/config/SIB12 scheduling/process state; exits non-zero when a critical check fails. It does **not** decode anything off the air — use a handset or `tests/zmq_verify_4g.sh` for that |
| `cmas4g-test`   | run the self-test suite (`tests/run-tests.sh`) |
| `cmas4g-generate-bin [--serial N] ["message"] [seconds]` | capture srsENB ZMQ output to a HackRF-playable `.bin` in `hackrf-tx-files/` (default 30 s) with a JSON sidecar. Serial is auto-advanced unless `--serial` is given |
| `cmas4g-transmit-bin [file.bin] [-f Hz] [-s Hz] [-x dB] [-y]` | loop a saved `.bin` file through the HackRF. Interactive file picker when run with no arguments |

Every command accepts `-h`/`--help` and prints a short usage (exit 0).

All commands use the `cmas4g-*` prefix so they are not confused with the
separate 5G `cmas5g-*` stack. There are no generic `cmas-*` aliases.

### Clock source (USRP path)

The B210 clock defaults to its internal oscillator. To use a 10 MHz external
reference or a GPSDO, pick one of:

- menu option **8 → Clock source (internal/external/gpsdo)**,
- `CMAS_CLOCK=external sudo -E cmas4g-start` (rewrites the config at start),
- or append `clock_source=external` (or `gpsdo`) to `device_args` in
  `config/enb_usrp.conf` yourself (a commented hint line ships in the file).

All three rewrite `device_args` to `type=b200[,clock_source=...]`; `internal`
strips the token back to the UHD default. The HackRF/ZMQ path ignores it.

### Band presets

`config/switch_band.sh <band>` (or menu option 6) switches presets for bands
**2, 3, 4, 5, 7, 12, 13, 28, 66** (default EARFCNs mid-range of the canonical
TS 36.101 table in `scripts/cmas_common.sh`, e.g. band 3 → 1575, band 28 →
9410); `config/switch_band.sh earfcn <N>` takes an explicit EARFCN.

### RF confirmation gate

Any RF start — menu option 1, `cmas4g-start`, `cmas4g-restart` — shows the red
banner and requires typing `YES` on a TTY before anything transmits. Scripted
use must opt out explicitly: `cmas4g-start -y`, or `CMAS_ASSUME_CAGE=1` in the
environment. Non-interactive starts without a bypass are refused.

Useful helper scripts (called directly, not linked into `/usr/local/bin`):

| Script | Purpose |
|--------|---------|
| `scripts/update_alert.sh "text" [--restart]` | rewrite `warning_message` in `config/sib.conf` |
| `scripts/switch_band.sh <band\|earfcn>` | switch band / EARFCN across the configs |
| `scripts/monitor.sh [enb\|epc\|hackrf\|all]` | tail live logs (`/tmp/cmas_*.log`) |
| `hackrf/hackrf_tx.sh` | HackRF transmit stage (ZMQ bridge → `hackrf_transfer`) |
| `hackrf/hackrf_check.sh` | HackRF preflight/diagnostics |
| `scripts/generate_hackrf_bin.sh` | capture srsENB ZMQ output to a HackRF-playable `.bin` |
| `scripts/transmit_hackrf_bin.sh` | loop a saved `.bin` through `hackrf_transfer` |

## First run — no hardware, no RF

You can validate the whole setup without any SDR attached and without
transmitting anything:

```bash
# 1. Static self-tests: layout, configs, srsRAN presence, band/serial helpers
tests/run-tests.sh --static       # no root, no hardware needed

# 2. Software end-to-end over the ZMQ virtual radio (no RF): starts a real
#    srsEPC+srsENB cell on the ZMQ profile, captures I/Q, decodes SIB1
#    offline and checks the PLMN inside it. Needs root + srsRAN binaries.
sudo tests/run-tests.sh --verify  # equivalently: sudo tests/zmq_verify_4g.sh

# 3. Record a replayable I/Q capture from the ZMQ cell (still no RF):
#    menu option 12 writes /tmp/cmas4g_capture_Ns.bin
sudo cmas4g-menu                  # -> option 12 "Capture to .bin file"
```

None of these touch an SDR: the cell runs on the ZMQ virtual radio and the
samples stay on localhost. See [`tests/README.md`](tests/README.md) and
[`docs/HACKRF_CAPTURE.md`](docs/HACKRF_CAPTURE.md).

## HackRF .bin generation and replay

For the HackRF path you can capture the srsENB ZMQ baseband to a file and then
loop that file on the air. This decouples generation from transmission and
makes it easy to replay a known-good waveform.

```bash
# Generate a 30-second .bin into hackrf-tx-files/ (hard-coded directory)
sudo cmas4g-generate-bin "TEST ALERT MESSAGE" 30

# Transmit it in a loop (interactive file picker if no argument)
sudo cmas4g-transmit-bin

# Or directly, skipping the cage confirmation for scripts
sudo cmas4g-transmit-bin /usr/src/cmas-pws-4g-dragonos/hackrf-tx-files/cmas4g_*.bin -y
```

Generated files are saved under `hackrf-tx-files/` with a `.json` sidecar that
records PLMN, band, EARFCN, frequency, sample rate, message and serial. The
`cmas4g-transmit-bin` command reads the sidecar so the frequency and sample
rate are automatic; use `-f` / `-s` to override.

`hackrf-tx-files/` is gitignored for user-generated captures; only the
research-known-good baseline waveform is kept as a reference. ZMQ-captured `.bin`
files are useful for testing and replay, but on some handsets they camp the cell
without displaying the alert because the captured srsENB waveform still expects a
UE attach path that the TX-only HackRF cannot provide.

## Quick start

```bash
# 1. Install (links cmas4g-* commands, does NOT rebuild srsRAN)
sudo ./install.sh

# 2. Validate the install and config
sudo tests/run-tests.sh          # or: cmas4g-test

# 3. Bring up the cell (USRP B210 path) and broadcast the alert
sudo cmas4g-start                # asks you to type YES before transmitting
                                 # (bypass: -y/--yes or CMAS_ASSUME_CAGE=1)
cmas4g-verify                    # audit config + process state (exit code
                                 # reflects failures; no on-air decode)

# HackRF path instead:
sudo cmas4g-start hackrf         # ZMQ profile + hackrf_tx.sh transmit stage
                                 # (no HackRF attached? the cell stays up in
                                 #  ZMQ-only software mode - nothing radiates)

# 4. Stop everything
sudo cmas4g-stop
```

**ZMQ-only software mode (no HackRF attached):** `cmas4g-start hackrf` without
a HackRF on USB is no longer an error — the start script prints a warning,
skips the TX stage, and leaves srsEPC + srsENB running as a pure software
cell (exit 0; nothing radiates). The baseband stream on the ZMQ tx_port can
still be exercised with `tests/run-tests.sh --verify` or captured to `.bin`
via menu option 12, and `cmas4g-verify` reports the state as informational
("ZMQ-only software mode") instead of failing. If a HackRF **is** attached
but the TX stage fails for another reason, the cell is torn down and the
start exits 1 as before.

See [`docs/QUICKSTART.md`](docs/QUICKSTART.md) for the HackRF path and the
step-by-step walkthrough, and [`docs/HACKRF_CAPTURE.md`](docs/HACKRF_CAPTURE.md)
to record the transmission to a replayable `.bin` capture.

## Documentation

- [`docs/README.md`](docs/README.md) — documentation index
- [`docs/QUICKSTART.md`](docs/QUICKSTART.md) — fastest path for USRP and HackRF
- [`docs/USRP_B210_GUIDE.md`](docs/USRP_B210_GUIDE.md) — USRP B210 specifics
- [`docs/HACKRF_GUIDE.md`](docs/HACKRF_GUIDE.md) — HackRF + ZMQ bridge
- [`docs/HACKRF_CAPTURE.md`](docs/HACKRF_CAPTURE.md) — record/replay `.bin` I/Q captures
- [`docs/CMAS_SIB12.md`](docs/CMAS_SIB12.md) — how the CMAS/SIB12 broadcast works
- [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) — common failures and fixes
- [`docs/SAFETY_AND_LEGAL.md`](docs/SAFETY_AND_LEGAL.md) — **read before transmitting**
- [`docs/AI_CONTEXT.md`](docs/AI_CONTEXT.md) — technical spec for maintainers / agents

## Research basis

Demonstrates the unauthenticated nature of the LTE/5G Public Warning System, per
*"On the Security of the Public Warning System in 5G Networks"*, Bitsikas et al.,
arXiv:2207.02506 (2022).
